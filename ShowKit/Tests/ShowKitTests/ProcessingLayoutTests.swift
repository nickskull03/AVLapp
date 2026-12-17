import XCTest
@testable import ShowKit

final class ProcessingLayoutTests: XCTestCase {
    @MainActor
    func testFindsTheLowCutOnEveryMixer() {
        for kind in [DeviceKind.behringerX32, .behringerWing, .demoAudio, .allenHeathDLive] {
            let driver = Drivers.make(config(kind), transport: FakeNetwork().factory)
            let strip = driver.groups.flatMap(\.strips).first { $0.style == .input }!
            let filters = strip.sections.compactMap(FilterLayout.init(section:))
            XCTAssertEqual(filters.count, 1, "\(kind)")
            XCTAssertNotNil(filters.first?.lowCut?.on, "\(kind)")
            // EQ, gate and compressor sections aren't filters.
            for section in strip.sections where ["eq", "gate", "comp"].contains(section.id) {
                XCTAssertNil(FilterLayout(section: section), "\(kind) \(section.id)")
            }
        }
    }

    @MainActor
    func testWingHasBothFiltersWithSlopes() {
        let driver = Drivers.make(config(.behringerWing), transport: FakeNetwork().factory)
        let strip = driver.groups.flatMap(\.strips).first { $0.style == .input }!
        let filters = strip.sections.first { $0.id == "filters" }.flatMap(FilterLayout.init(section:))
        XCTAssertNotNil(filters?.lowCut?.slope)
        XCTAssertNotNil(filters?.highCut?.slope)
        XCTAssertNotNil(filters?.highCut?.on)
    }

    @MainActor
    func testFindsPanAndSends() {
        for kind in [DeviceKind.behringerX32, .behringerWing, .demoAudio] {
            let driver = Drivers.make(config(kind), transport: FakeNetwork().factory)
            let strip = driver.groups.flatMap(\.strips).first { $0.style == .input }!
            let mix = strip.sections.first { $0.id == "sends" }.flatMap(MixLayout.init(section:))
            XCTAssertNotNil(mix?.pan, "\(kind)")
            XCTAssertFalse(mix?.sends.isEmpty ?? true, "\(kind)")
            let comp = strip.sections.first { $0.id == "comp" }!
            XCTAssertNil(MixLayout(section: comp), "\(kind)")
        }
    }

    func testFilterResponse() {
        // −3 dB at the corner, and the slope's worth an octave further out.
        XCTAssertEqual(FilterLayout.response(side: .low, cutoff: 100, slope: 12, at: 100), -3.01, accuracy: 0.01)
        XCTAssertEqual(FilterLayout.response(side: .low, cutoff: 100, slope: 12, at: 25), -24, accuracy: 0.2)
        XCTAssertEqual(FilterLayout.response(side: .high, cutoff: 10_000, slope: 6, at: 1000), 0, accuracy: 0.05)
        XCTAssertEqual(FilterLayout.slope(fromOption: "24"), 24)
        XCTAssertEqual(FilterLayout.slope(fromOption: "18 dB/oct"), 18)
    }

    func testSendNames() {
        XCTAssertEqual(MixLayout.shortName("Send to bus 3"), "Bus 3")
        XCTAssertEqual(MixLayout.shortName("Send to mix 2"), "Mix 2")
        XCTAssertEqual(MixLayout.shortName("Aux 4"), "Aux 4")
    }
}
