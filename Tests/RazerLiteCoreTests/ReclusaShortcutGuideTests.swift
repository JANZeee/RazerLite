import Testing
@testable import RazerLiteCore

struct ReclusaShortcutGuideTests {
    private let fixture = ReclusaBrightnessFixtures()

    @Test func physicalKeysAndRepeatBehaviorFollowProduct756Guide() throws {
        let device = fixture.device()
        let guide = try #require(ReclusaShortcutGuide(for: device))
        #expect(guide.dim == "Fn + [" && guide.brighten == "Fn + ]")
        #expect(guide.battery == "Fn + 退格键")
        #expect(guide.effectPrefix == "Fn + 空格键")
        #expect(guide.effects.map(\.digit) == [1, 2, 3, 4, 5, 6, 7, 8, 9, 0])
        #expect(guide.effects.map(\.title) == [
            "关灯", "常亮", "呼吸", "光谱循环", "波浪", "响应", "星光", "涟漪", "旋转", "向外放射"
        ])
        #expect(guide.repeatDigits(.color) == "2、3、6、7、8、0")
        #expect(guide.repeatDigits(.direction) == "5、9")
        #expect(guide.effects.filter { $0.repeatAction == nil }.map(\.digit) == [1, 4])
        #expect(AdapterCatalog.assess(device).capability("rgb")?.routeAvailable == false)
    }

    @Test func guideRequiresTheExistingReclusaReceiverRoute() throws {
        let changes: [[String: Any]] = [
            ["productID": 0x02F4], ["productID": 0x02F6], ["productID": 0x02E3],
            ["productID": 0x02D8, "product": "Razer Huntsman Signature Edition"],
            ["vendorID": 0x1234], ["transport": "Bluetooth LE"], ["product": "Razer Reclusa X Mini 65%"],
            ["isBuiltIn": true], ["isVirtual": true], ["maxFeatureReportSize": 89]
        ]
        for change in changes {
            let device = DeviceInfo(id: "fixture", interfaces: [
                try fixture.modified(change, number: 1), try fixture.modified(change)
            ])
            #expect(ReclusaShortcutGuide(for: device) == nil)
        }
        #expect(ReclusaShortcutGuide(for: DeviceInfo(id: "control-only", interfaces: [fixture.interface(3)])) == nil)
        #expect(ReclusaShortcutGuide(for: DeviceInfo(id: "input-only", interfaces: [fixture.interface(1)])) == nil)
    }
}
