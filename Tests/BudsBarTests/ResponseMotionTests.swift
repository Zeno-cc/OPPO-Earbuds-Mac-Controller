import XCTest
@testable import BudsBar

final class ResponseMotionTests: XCTestCase {
    func testBezierInvertsTimeAndClamps() {
        // At parameter u = 1/2 all three curves have y = 1/2.
        XCTAssertEqual(ResponseMotion.ease(0.2), 0.5, accuracy: 1e-8)
        XCTAssertEqual(ResponseMotion.smooth(0.35), 0.5, accuracy: 1e-8)
        XCTAssertEqual(ResponseMotion.accelerate(0.65), 0.5, accuracy: 1e-8)
        for curve in [ResponseMotion.ease, ResponseMotion.smooth, ResponseMotion.accelerate] {
            XCTAssertEqual(curve(-1), 0)
            XCTAssertEqual(curve(2), 1)
        }
    }

    func testIdleSkippedFramesRestartAndEnd() {
        let start = ContinuousClock.now
        let now = start.advanced(by: .milliseconds(420))
        XCTAssertEqual(ResponseMotion.elapsed(since: nil, at: now, duration: 0.56), 0.56)
        XCTAssertEqual(ResponseMotion.elapsed(since: start, at: now, duration: 0.56), 0.42, accuracy: 1e-9)
        XCTAssertEqual(ResponseMotion.elapsed(since: now, at: now, duration: 0.56), 0)
        XCTAssertEqual(ResponseMotion.elapsed(since: start, at: now, duration: 0.28), 0.28)
    }
}
