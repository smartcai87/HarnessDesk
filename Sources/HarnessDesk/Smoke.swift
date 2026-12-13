#if DEBUG
import AppKit
import HarnessCore

/// Only ever drives the two local test applications. Never selects the user's apps.
@MainActor
func runSmoke(_ desk: Desk) async {
    var spawned = [NSRunningApplication]()
    defer {
        desk.release()
        for app in spawned { app.terminate() }
        NSApp.terminate(nil)
    }
    guard AXIsProcessTrusted() else { print("SKIP - accessibility unavailable"); return }
    func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds:UInt64(seconds * 1_000_000_000)) }
    let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build")
    var fixtures = [Client]()
    for name in ["FixtureOne","FixtureTwo"] {
        let path = root.appendingPathComponent(name+".app")
        guard let client = Client(path), client.id == "dev.smart.HarnessDesk.Test."+name, client.running == nil else {
            print("SKIP - unexpected fixture"); return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.addsToRecentItems = false
        guard let app = try? await NSWorkspace.shared.openApplication(at:path,configuration:config) else { print("Cannot open fixture"); return }
        spawned.append(app)
        fixtures.append(client)
    }
    desk.clients = fixtures
    await pause(0.7)
    let a = spawned[0], b = spawned[1]
    guard let w1 = TargetWindow.list(in:a).first, let w2 = TargetWindow.list(in:b).first,
          let oldA = w1.frame, let oldB = w2.frame else { print("SKIP - no test window"); return }
    print("before hidden",a.isHidden,b.isHidden,"pids",a.processIdentifier,b.processIdentifier,oldA,oldB,"test IDs",w1.id,w2.id)
    desk.show(fixtures[0])
    await pause(1.22)
    let first = w1.frame == desk.stage && !a.isHidden && b.isHidden && a.isActive
    print("First switch",first, "frame", w1.frame as Any, "target",desk.stage as Any,"active",a.isActive,"other hidden",b.isHidden)
    desk.show(fixtures[1])
    await pause(1.22)
    let second = w2.frame == desk.stage && a.isHidden && !b.isHidden && b.isActive
    print("Second switch",second, "frame", w2.frame as Any,"active",b.isActive,"other hidden",a.isHidden)
    desk.release()
    await pause(0.5)
    print("hidden after restore",a.isHidden,b.isHidden)
    let restored = w1.frame == oldA && w2.frame == oldB && !a.isHidden && !b.isHidden
    print("Restored",restored, "window 1", w1.frame as Any, "window 2",w2.frame as Any)
    print(first && second && restored ? "PASS" : "FAIL")
}
#endif
