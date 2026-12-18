import XCTest
@testable import ShowKit

@MainActor
final class RoutingTests: XCTestCase {
    func testX32PagesFollowTheFirmwareTabs() {
        let net = FakeNetwork()
        let driver = Drivers.make(config(.behringerX32), transport: net.factory)
        XCTAssertEqual(driver.routing.pages.map(\.title),
                       ["Home", "Out 1-16", "Aux Out", "P16 Out", "Card Out", "AES50-A", "AES50-B", "XLR Out", "User In", "User Out"])
        XCTAssertEqual(BehringerDriver.inputBlockSources.count, 24)
        XCTAssertEqual(BehringerDriver.auxBlockSources.count, 16)
        XCTAssertEqual(BehringerDriver.outputBlockSources.count, 36)
        XCTAssertEqual(BehringerDriver.xlrBlockSources(secondHalf: true).count, 36)
        XCTAssertEqual(BehringerDriver.xlrBlockSources(secondHalf: true)[0], "Local 5-8")
        XCTAssertEqual(BehringerDriver.outputSignalSources.count, 77)
        XCTAssertEqual(BehringerDriver.outputTaps.count, 11)
    }

    func testX32RoutesAsIndexesAndReadsWhenThePageOpens() {
        let net = FakeNetwork()
        let driver = Drivers.make(config(.behringerX32), transport: net.factory)
        let sink = SinkRecorder(driver)
        driver.start()
        driver.send("route.in.9-16", .number(4))
        driver.send("route.main.3.src", .number(4))
        driver.send("route.xlr.5-8", .number(20))
        XCTAssertEqual(net.last.sentOSC, [
            OSCMessage("/config/routing/IN/9-16", [.int(4)]),
            OSCMessage("/outputs/main/03/src", [.int(4)]),
            OSCMessage("/config/routing/OUT/5-8", [.int(20)])
        ])
        net.last.reply(OSCMessage("/config/routing/AES50A/1-8", [.int(21)]))
        XCTAssertEqual(sink.values["route.AES50A.1-8"], .number(21))

        net.last.clear()
        driver.routingOpened("home")
        XCTAssertTrue(net.last.sentOSC.map(\.address).contains("/-config/routing/routswitch"))
        XCTAssertTrue(net.last.sentOSC.allSatisfy(\.arguments.isEmpty))
        driver.stop()
    }

    func testXAirExplainsInsteadOfGuessing() {
        let net = FakeNetwork()
        let driver = Drivers.make(config(.behringerXAir), transport: net.factory)
        XCTAssertTrue(driver.routing.pages.isEmpty)
        XCTAssertNotNil(driver.routing.note)
    }

    func testWingPatchesAGroupThenANumber() {
        let net = FakeNetwork()
        let driver = Drivers.make(config(.behringerWing), transport: net.factory)
        let sink = SinkRecorder(driver)
        XCTAssertEqual(driver.routing.pages.first?.title, "Inputs")
        XCTAssertEqual(driver.routing.pages.count, 12)
        driver.start()
        driver.send("route.ch.1.grp", .number(1))
        driver.send("route.ch.1.in", .number(2))
        driver.send("route.out.a.5.grp", .number(14))
        driver.send("route.altsw", .number(1))
        XCTAssertEqual(net.last.sentOSC, [
            OSCMessage("/ch/1/in/conn/grp", [.string("LCL")]),
            OSCMessage("/ch/1/in/conn/in", [.int(3)]),
            OSCMessage("/io/out/A/5/grp", [.string("BUS")]),
            OSCMessage("/io/altsw", [.int(1)])
        ])
        net.last.reply(OSCMessage("/ch/2/in/conn/altgrp", [.string("USB")]))
        net.last.reply(OSCMessage("/ch/2/in/conn/altin", [.string("7"), .float(0.1), .int(7)]))
        XCTAssertEqual(sink.values["route.ch.2.alt.grp"], .number(7))
        XCTAssertEqual(sink.values["route.ch.2.alt.in"], .number(6))

        let row = driver.routing.pages[0].sections[1].rows[0]
        XCTAssertEqual(row.numberCount(forGroup: 0), 0) // Off
        XCTAssertEqual(row.numberCount(forGroup: 1), 8) // Local
        XCTAssertEqual(row.numberCount(forGroup: 8), 64) // Card
        driver.stop()
    }

    func testYamahaCLPatchesOutputsByName() {
        let net = FakeNetwork()
        let driver = Drivers.make(config(.yamahaRCP) { $0.variant = "clql" }, transport: net.factory)
        let sink = SinkRecorder(driver)
        XCTAssertEqual(driver.routing.pages.map(\.title), ["Input Patch", "Dante Out", "Omni Out", "Slot Out", "Digital / 2TR"])
        XCTAssertTrue(driver.routing.pages[0].sections[0].rows.allSatisfy(\.readOnly))
        driver.start()
        driver.send("route.dante.DanteOutPort.3", .number(2))
        driver.send("route.slot.SlotOut2Port.4", .number(0))
        XCTAssertEqual(net.last.sentLines, [
            "set MIXER:Current/DanteOutPort/Patch 2 0 \"MIX2\"",
            "set MIXER:Current/SlotOut2Port/Patch 0 3 \"NONE\""
        ])
        net.last.reply(line: "NOTIFY set MIXER:Current/OmniOutPort/Patch 1 0 \"ST L\"")
        net.last.reply(line: "OK get MIXER:Current/InCh/Patch 4 0 \"SLOT2 3\"")
        net.last.reply(line: "OK get MIXER:Current/DanteOutPort/Patch 0 0 \"CAS MIX1\"")
        XCTAssertEqual(sink.values["route.omni.OmniOutPort.2"], .number(33))
        XCTAssertEqual(sink.values["route.in.5"], .number(1 + 64 + 32 + 16 + 2))
        XCTAssertNil(sink.values["route.dante.DanteOutPort.1"])
        XCTAssertEqual(sink.info["route.dante.DanteOutPort.1"], "CAS MIX1")
        driver.stop()
    }

    func testOtherYamahasAndAllenHeathExplain() {
        let net = FakeNetwork()
        let tf = Drivers.make(config(.yamahaRCP) { $0.variant = "tf" }, transport: net.factory)
        XCTAssertTrue(tf.routing.pages.isEmpty)
        XCTAssertNotNil(tf.routing.note)
        let dm7 = Drivers.make(config(.yamahaRCP) { $0.variant = "dm7" }, transport: net.factory)
        XCTAssertEqual(dm7.routing.pages.first?.sections.first?.rows.count, 120)
        for kind in [DeviceKind.allenHeathSQ, .allenHeathQu, .allenHeathQuClassic, .allenHeathDLive] {
            let driver = Drivers.make(config(kind), transport: net.factory)
            XCTAssertTrue(driver.routing.pages.isEmpty, "\(kind)")
            XCTAssertNotNil(driver.routing.note, "\(kind)")
        }
        let lights = Drivers.make(config(.grandMA3), transport: net.factory)
        XCTAssertTrue(lights.routing.isEmpty)
    }

    func testDemoRoutingAnswersAndDeviceShowsAChoiceAtOnce() {
        let net = FakeNetwork()
        let device = Device(config: DeviceConfig(kind: .demoAudio), transport: net.factory)
        XCTAssertEqual(device.routing.pages.map(\.title), ["Inputs", "Outputs"])
        device.connect()
        XCTAssertEqual(device.control("route.in.1").value, .number(17))
        device.choose("route.in.1", 3)
        XCTAssertEqual(device.control("route.in.1").value, .number(3))
        device.disconnect()
    }

    func testBlockNames() {
        XCTAssertEqual(RoutingLists.blocks("AES50-A", count: 48).last, "AES50-A 41-48")
        XCTAssertEqual(RoutingLists.blocks("Local", count: 6, size: 4), ["Local 1-4", "Local 5-6"])
        XCTAssertEqual(RoutingLists.numbered("Ch", 2), ["Ch 1", "Ch 2"])
    }
}
