import Foundation
import OverglossCore
import OverglossTestSupport
import Testing

@Suite("Shortcuts of every action, and the last area again")
struct QuickControlTests {
    private func decode(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    @Test("158: every action has its own shortcut, which can be changed, removed and saved")
    func everyAction() throws {
        var settings = AppSettings()
        let defaults = ShortcutAction.allCases.map { settings[$0] }
        #expect(defaults.allSatisfy { $0?.isUsable == true })
        #expect(Set(defaults).count == ShortcutAction.allCases.count)
        #expect(settings.duplicateShortcuts.isEmpty)
        for (index, action) in ShortcutAction.allCases.enumerated() {
            let other = Shortcut(keyCode: UInt32(100 + index), modifiers: [.command])
            settings[action] = index.isMultiple(of: 2) ? other : nil
            #expect(settings[action] == (index.isMultiple(of: 2) ? other : nil))
        }
        let copy = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(copy == settings)
        #expect(copy.shortcuts == settings.shortcuts)
    }

    @Test("158: of two actions with the same shortcut, the later one doesn't get it")
    func duplicates() {
        var settings = AppSettings()
        settings[.window] = settings[.area]
        settings[.live] = settings[.area]
        #expect(settings.duplicateShortcuts == [.window, .live])
        settings[.window] = nil
        settings[.stopLive] = nil
        #expect(settings.duplicateShortcuts == [.live])
    }

    @Test("159: a new action never takes a shortcut that the user already chose for something else")
    func update() throws {
        // Settings of 0.9 don't know the three new actions.
        #expect(try decode("{}") == AppSettings())
        let used = AppSettings()[.live].map { "{\"keyCode\":\($0.keyCode),\"modifiers\":\($0.modifiers.rawValue)}" } ?? ""
        let settings = try decode("{\"windowShortcut\":\(used)}")
        #expect(settings[.window] == AppSettings()[.live])
        #expect(settings[.live] == nil)
        #expect(settings[.lastArea] == AppSettings()[.lastArea])
        #expect(settings.duplicateShortcuts.isEmpty)
        // One that was saved is the user's own choice, also when it is taken.
        let chosen = try decode("{\"windowShortcut\":\(used),\"liveShortcut\":\(used)}")
        #expect(chosen[.live] == chosen[.window])
    }

    @Test("159: whatever was chosen, removed, swapped or used twice before the update stays, and nothing new collides with it")
    func everyOldChoice() throws {
        let defaults = AppSettings(), old: [ShortcutAction] = [.area, .display, .window]
        let new = ShortcutAction.allCases.filter { !old.contains($0) }
        let keys = ["areaShortcut", "displayShortcut", "windowShortcut"]
        let choices: [Shortcut?] = [nil, Shortcut(keyCode: 100, modifiers: [.command])] + ShortcutAction.allCases.map { defaults[$0] }
        func json(_ shortcut: Shortcut?) -> String {
            shortcut.map { "{\"keyCode\":\($0.keyCode),\"modifiers\":\($0.modifiers.rawValue)}" } ?? "null"
        }
        for area in choices {
            for display in choices {
                for window in choices {
                    let chosen = [area, display, window]
                    let settings = try decode("{" + zip(keys, chosen).map { "\"\($0)\":\(json($1))" }.joined(separator: ",") + "}")
                    #expect(old.map { settings[$0] } == chosen)
                    #expect(new.allSatisfy { settings[$0] == (chosen.contains(defaults[$0]) ? nil : defaults[$0]) })
                    #expect(settings.duplicateShortcuts.isSubset(of: old), "it was twice there before")
                    // The next start changes nothing more.
                    #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)) == settings)
                }
            }
        }
    }

    private let left = DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2)
    private let right = DisplayGeometry(id: 2, frame: CGRect(x: 1000, y: 0, width: 500, height: 800), scale: 1)

    @Test("160: the last area is the same place again, on every display it touched")
    func again() throws {
        let area = CGRect(x: 900, y: 100, width: 200, height: 50)
        let last = try #require(LastArea(area, on: [left, right]))
        #expect(last.regions(on: [left, right]) == SelectionPlanner.regions(for: area, on: [left, right]))
        #expect(last.regions(on: [left, right])?.count == 2)
        // In another order, too.
        #expect(last.regions(on: [right, left])?.count == 2)
    }

    @Test("160: when a display of the area changed or went, the place is unknown and nothing is captured")
    func displays() throws {
        let last = try #require(LastArea(CGRect(x: 100, y: 100, width: 200, height: 50), on: [left, right]))
        #expect(last.regions(on: [left]) != nil, "the other display has nothing to do with it")
        #expect(last.regions(on: []) == nil)
        #expect(last.regions(on: [right]) == nil)
        let scaled = DisplayGeometry(id: 1, frame: left.frame, scale: 1)
        let moved = DisplayGeometry(id: 1, frame: left.frame.offsetBy(dx: -1000, dy: 0), scale: 2)
        #expect(last.regions(on: [scaled]) == nil)
        #expect(last.regions(on: [moved]) == nil)
        // Another one where it was.
        #expect(last.regions(on: [DisplayGeometry(id: 7, frame: left.frame, scale: 2)]) == nil)
        // It is back.
        #expect(last.regions(on: [left, right]) != nil)
    }

    @Test("160: an area nobody can see is not remembered")
    func nowhere() {
        #expect(LastArea(CGRect(x: 5000, y: 100, width: 200, height: 50), on: [left]) == nil)
        #expect(LastArea(CGRect(x: 100, y: 100, width: 1, height: 1), on: [left]) == nil)
        #expect(LastArea(CGRect(x: 100, y: 100, width: 100, height: 100), on: []) == nil)
    }

    @Test("160: a whole display is remembered as one")
    func wholeDisplay() throws {
        #expect(try #require(LastArea(left.frame, on: [left, right])).isWholeDisplay)
        #expect(try !#require(LastArea(left.frame.insetBy(dx: 5, dy: 0), on: [left, right])).isWholeDisplay)
        #expect(try !#require(LastArea(left.frame.union(right.frame), on: [left, right])).isWholeDisplay)
    }

    private func shot(_ display: DisplayGeometry) -> CapturedImage {
        CapturedImage(
            source: FakePixels(width: display.pixelSize.width, height: display.pixelSize.height), placement: ImagePlacement(display: display),
            dock: CGRect(x: 0, y: display.pixelSize.height - 100, width: display.pixelSize.width, height: 100))
    }

    @Test("160: a whole display again still leaves the Dock out, and an area is cut out of the new pictures")
    func pictures() throws {
        let shots = [shot(right), shot(left)]
        let whole = try #require(LastArea(left.frame, on: [left, right])?.parts(of: shots))
        #expect(whole.map(\.placement) == [ImagePlacement(display: left)])
        #expect(whole.first?.dock == shots[1].dock)
        let last = try #require(LastArea(CGRect(x: 900, y: 100, width: 200, height: 50), on: [left, right]))
        let parts = try #require(last.parts(of: shots))
        #expect(parts.map(\.placement) == [
            ImagePlacement(display: right, origin: CGPoint(x: 0, y: 650)), ImagePlacement(display: left, origin: CGPoint(x: 1800, y: 1300)),
        ])
        #expect(parts.map(\.size) == [CGSize(width: 100, height: 50), CGSize(width: 200, height: 100)])
        #expect(parts.allSatisfy { $0.dock == nil })
        #expect(last.parts(of: [shot(left)]) == nil)
    }
}
