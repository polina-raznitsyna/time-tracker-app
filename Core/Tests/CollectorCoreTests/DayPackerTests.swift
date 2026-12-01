import AVFoundation
import XCTest
@testable import CollectorCore

final class DayPackerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("packer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func grayFrame(_ level: Double) -> Data {
        let context = FrameImage.makeCanvas()!
        context.setFillColor(CGColor(gray: level, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: Constants.frameWidth, height: Constants.frameHeight))
        return FrameImage.encodeHEIC(context.makeImage()!)!
    }

    func testPacksDayWithFirstFrameAfterMidnight() async throws {
        let frames = FrameStore(root: root)
        let day: Int64 = 20_000 * 86_400
        let seconds: [Int64] = [5 * 3600 + 13 * 60 + 40, 5 * 3600 + 13 * 60 + 50, 5 * 3600 + 14 * 60, 9 * 3600, 9 * 3600 + 10]
        for (index, second) in seconds.enumerated() {
            try frames.writeFrame(grayFrame(Double(index) / 5), ts: day + second)
        }
        // Битый кадр пропускается, а не блокирует день.
        try Data("broken".utf8).write(to: frames.dayFolder(day).appendingPathComponent("10-00-00.heic"))
        // Остаток прошлой неудачной упаковки.
        try Data().write(to: frames.dayFolder(day).appendingPathComponent(Constants.dayVideoPartName))

        let report = await DayPacker(frames: frames).packPending(now: day + 86_400 + 600)
        XCTAssertEqual(report.packedDays, [FrameStore.dayName(day)])
        XCTAssertTrue(report.failedDays.isEmpty, "\(report.failedDays)")

        let folder = frames.dayFolder(day)
        let remaining = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(remaining, [Constants.dayVideoName])

        // Чёрный кадр на нуле плюс пять настоящих на своих отметках.
        let asset = AVURLAsset(url: folder.appendingPathComponent(Constants.dayVideoName))
        let track = try await asset.loadTracks(withMediaType: .video).first!
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var times: [Int64] = []
        while let sample = output.copyNextSampleBuffer() {
            for index in 0..<CMSampleBufferGetNumSamples(sample) {
                var timing = CMSampleTimingInfo()
                XCTAssertEqual(CMSampleBufferGetSampleTimingInfo(sample, at: index, timingInfoOut: &timing), noErr)
                let seconds = timing.presentationTimeStamp.seconds
                guard seconds.isFinite else {
                    XCTFail("Invalid presentation timestamp for sample \(index)")
                    continue
                }
                times.append(Int64(seconds.rounded()))
            }
        }
        XCTAssertEqual(times, [0] + seconds)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, Double(seconds.last! + Constants.tickInterval), accuracy: 0.001)

        // Проверяем, что кадр можно получить по времени дня без проигрывания видео с начала.
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for second in [Int64(0)] + seconds {
            let result = try await generator.image(at: CMTime(value: second, timescale: 1))
            XCTAssertEqual(result.actualTime.seconds, Double(second), accuracy: 0.001)
            XCTAssertEqual(result.image.width, Constants.frameWidth)
            XCTAssertEqual(result.image.height, Constants.frameHeight)
        }
    }

    func testTodayIsNeverPacked() async throws {
        let frames = FrameStore(root: root)
        let now: Int64 = 20_000 * 86_400 + 3600
        try frames.writeFrame(grayFrame(0.5), ts: now - 10)
        let report = await DayPacker(frames: frames).packPending(now: now)
        XCTAssertTrue(report.packedDays.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: frames.frameURL(now - 10).path))
    }
}
