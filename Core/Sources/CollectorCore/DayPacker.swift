import AVFoundation
import CoreVideo
import Foundation
import os

/// Упаковывает прошедшие дни по UTC: кадры дня → одно видео HEVC `day.mov`, кадры удаляются.
///
/// В видео каждый кадр стоит на отметке «секунд от полуночи UTC», поэтому кадр 11:13:40
/// лежит на 11:13:40. Плеер держит кадр до следующего, так что дыры в записи видно
/// только по тикам в базе. Базу упаковщик не трогает, работает только с файлами.
public actor DayPacker {
    public struct Report: Sendable {
        public var packedDays: [String] = []
        public var failedDays: [String: String] = [:]
        /// Упаковка уже шла, этот вызов ничего не делал.
        public var skipped = false
    }

    private let frames: FrameStore
    private let log = Logger(subsystem: Constants.logSubsystem, category: "packer")
    private var isRunning = false

    public init(frames: FrameStore) {
        self.frames = frames
    }

    /// Пакует все готовые дни. Повторный вызов во время работы сразу возвращает пустой отчёт.
    public func packPending(now: Int64) async -> Report {
        var report = Report()
        guard !isRunning else {
            report.skipped = true
            return report
        }
        isRunning = true
        defer { isRunning = false }

        for folder in frames.daysReadyToPack(now: now) {
            let day = folder.lastPathComponent
            do {
                if try await pack(folder) {
                    report.packedDays.append(day)
                    log.info("packed \(day, privacy: .public)")
                }
            } catch {
                report.failedDays[day] = String(describing: error)
                log.error("packing \(day, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
        }
        return report
    }

    /// Возвращает true, если день упакован сейчас.
    func pack(_ folder: URL) async throws -> Bool {
        let fileManager = FileManager.default
        let video = folder.appendingPathComponent(Constants.dayVideoName)
        let part = folder.appendingPathComponent(Constants.dayVideoPartName)
        let contents = try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)

        if fileManager.fileExists(atPath: video.path) {
            // Сбой между переименованием и удалением кадров: дочистить.
            removeLeftovers(contents)
            return false
        }
        try? fileManager.removeItem(at: part)

        let inputs = contents
            .compactMap { url -> (url: URL, second: Int64)? in
                FrameStore.secondsFromMidnight(frameName: url.lastPathComponent).map { (url, $0) }
            }
            .sorted { $0.second < $1.second }
        guard let last = inputs.last else {
            removeLeftovers(contents)
            return false
        }

        do {
            let written = try await writeVideo(inputs, to: part)
            let counted = try await countFrames(part)
            guard counted == written else {
                throw PackError.frameCountMismatch(expected: written, actual: counted)
            }
            if rename(part.path, video.path) != 0 {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        } catch {
            try? fileManager.removeItem(at: part)
            throw error
        }
        log.info("\(folder.lastPathComponent, privacy: .public): \(inputs.count) frames, last at \(last.second)s")
        removeLeftovers(contents)
        return true
    }

    private func removeLeftovers(_ contents: [URL]) {
        for url in contents where url.pathExtension == "heic" || url.pathExtension == "tmp" {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Пишет видео, возвращает число записанных кадров. Нечитаемые кадры пропускаются.
    private func writeVideo(_ inputs: [(url: URL, second: Int64)], to output: URL) async throws -> Int {
        let width = Constants.frameWidth
        let height = Constants.frameHeight
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 1_000_000,
                AVVideoMaxKeyFrameIntervalKey: 6,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        guard writer.canAdd(input) else { throw PackError.writer("cannot add input") }
        writer.add(input)
        guard writer.startWriting() else { throw PackError.writer(writer.error?.localizedDescription ?? "startWriting failed") }
        writer.startSession(atSourceTime: .zero)

        var written = 0
        var lastSecond: Int64 = 0

        // Чёрный кадр на нуле: видео честно показывает «записи нет» до первого кадра дня.
        var queue: [(image: () -> CGImage?, second: Int64)] = []
        if let first = inputs.first, first.second > 0 {
            queue.append(({ FrameImage.black() }, 0))
        }
        for item in inputs {
            let url = item.url
            queue.append(({ FrameImage.load(url) }, item.second))
        }

        for item in queue {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            if writer.status == .failed {
                throw PackError.writer(writer.error?.localizedDescription ?? "writer failed")
            }
            let appended = try autoreleasepool { () -> Bool in
                guard let image = item.image() else {
                    log.error("unreadable frame at \(item.second)s skipped")
                    return false
                }
                guard let pool = adaptor.pixelBufferPool else { throw PackError.writer("no pixel buffer pool") }
                let buffer = try makeBuffer(from: image, pool: pool, width: width, height: height)
                let time = CMTime(value: CMTimeValue(item.second), timescale: 1)
                guard adaptor.append(buffer, withPresentationTime: time) else {
                    throw PackError.writer(writer.error?.localizedDescription ?? "append failed")
                }
                return true
            }
            if appended {
                written += 1
                lastSecond = item.second
            }
        }

        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(lastSecond + Constants.tickInterval), timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw PackError.writer(writer.error?.localizedDescription ?? "finishWriting failed")
        }
        return written
    }

    private func makeBuffer(from image: CGImage, pool: CVPixelBufferPool, width: Int, height: Int) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created) == kCVReturnSuccess, let buffer = created else {
            throw PackError.writer("cannot create pixel buffer")
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: FrameImage.colorSpace, bitmapInfo: FrameImage.bitmapInfo
        ) else {
            throw PackError.writer("cannot create drawing context")
        }
        FrameImage.drawFitted(image, in: context, width: width, height: height)
        return buffer
    }

    /// Считает кадры в готовом файле без декодирования.
    private func countFrames(_ url: URL) async throws -> Int {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return 0 }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        guard reader.startReading() else { throw PackError.writer(reader.error?.localizedDescription ?? "cannot read video") }
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            count += CMSampleBufferGetNumSamples(sample)
        }
        if reader.status == .failed {
            throw PackError.writer(reader.error?.localizedDescription ?? "reading video failed")
        }
        return count
    }
}

enum PackError: Error, CustomStringConvertible {
    case frameCountMismatch(expected: Int, actual: Int)
    case writer(String)

    var description: String {
        switch self {
        case let .frameCountMismatch(expected, actual): return "frame count mismatch: wrote \(expected), video has \(actual)"
        case let .writer(message): return message
        }
    }
}
