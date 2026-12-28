import Foundation
import OverglossCore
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
}
