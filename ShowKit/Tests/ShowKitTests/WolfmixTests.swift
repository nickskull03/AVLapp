import XCTest
@testable import ShowKit

@MainActor
final class WolfmixTests: XCTestCase {
    private func make(channel: Int = 1, count: Int = 8) -> (ConsoleDriver, FakeNetwork, SinkRecorder) {
        let net = FakeNetwork()
        let driver = Drivers.make(config(.wolfmix) { $0.host = "WIDI Bud Pro"; $0.midiChannel = channel; $0.count = count }, transport: net.factory)
        return (driver, net, SinkRecorder(driver))
    }

    func testIsALightingDeskReachedByMIDIDeviceName() {
        let (driver, net, sink) = make()
        XCTAssertEqual(DeviceKind.wolfmix.domain, .lighting)
        XCTAssertTrue(DeviceKind.wolfmix.usesMIDIDevice)
        XCTAssertTrue(DeviceKind.wolfmix.usesMIDIChannel)
        XCTAssertEqual(DeviceConfig(kind: .wolfmix).count, 8)
        XCTAssertEqual(driver.groups.map(\.title), ["Faders", "Presets", "Master"])
        XCTAssertEqual(driver.groups[0].strips.count, 8)
        XCTAssertEqual(driver.groups[1].strips.count, 16)
        driver.start()
        XCTAssertEqual(net.last.spec, .midi(device: "WIDI Bud Pro"))
        net.last.becomeReady()
        XCTAssertEqual(sink.states.last, .sending)
        XCTAssertTrue(sink.synced)
    }

    func testSendsTheDocumentedMap() {
        let (driver, net, _) = make(channel: 3)
        driver.start()
        driver.send("fader.2.level", .level(1))
        driver.send("master.level", .level(0.5))
        driver.send("speed.level", .level(0))
        driver.send("fader.1.flash", .press(true))
        driver.send("fader.1.flash", .press(false))
        driver.send("preset.16.go", .press(true))
        driver.send("master.blackout", .press(true))
        driver.send("master.tap", .press(true))
        XCTAssertEqual(net.last.sent.map { [UInt8]($0) }, [
            [0xB2, 2, 127],
            [0xB2, 20, 64],
            [0xB2, 21, 0],
            [0x92, 36, 127],
            [0x82, 36, 0],
            [0x92, 75, 127],
            [0x92, 80, 127],
            [0x92, 81, 127]
        ])
    }

    func testCCsFromTheDeskMoveFaders() {
        let (driver, net, sink) = make()
        driver.start()
        net.last.reply(Data([0xB0, 4, 127, 0xB1, 5, 127, 0xB0, 20, 0]))
        XCTAssertEqual(sink.values["fader.4.level"], .level(1))
        XCTAssertNil(sink.values["fader.5.level"]) // another channel
        XCTAssertEqual(sink.values["master.level"], .level(0))
    }

    func testFaderCountIsClamped() {
        XCTAssertEqual(make(count: 40).0.groups[0].strips.count, 16)
        XCTAssertEqual(make(count: 0).0.groups[0].strips.count, 1)
    }
}
