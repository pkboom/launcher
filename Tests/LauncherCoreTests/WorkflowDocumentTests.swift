@testable import LauncherCore
import XCTest

@MainActor
final class WorkflowDocumentTests: XCTestCase {
    var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("wfdoc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testCreatedWorkflowRunsInTheEngine() async throws {
        var doc = try WorkflowDocument.create(in: folder, name: "My Search")
        let kw = doc.addObject(type: "alfred.workflow.input.keyword", at: CGPoint(x: 30, y: 40))
        doc.updateConfig(kw, ["keyword": "hi", "argumenttype": 0, "text": "Say {query}"])
        let url = doc.addObject(type: "alfred.workflow.action.openurl", at: CGPoint(x: 250, y: 40))
        doc.updateConfig(url, ["url": "https://example.com/?q={query}"])
        doc.connect(from: kw, to: url)
        doc.connect(from: kw, to: url)
        try doc.save()

        let reloaded = try WorkflowDocument.load(from: doc.directory)
        XCTAssertEqual(reloaded.name, "My Search")
        XCTAssertEqual(reloaded.bundleID, "launcher.my-search")
        XCTAssertEqual(reloaded.position(of: kw), CGPoint(x: 30, y: 40))
        XCTAssertEqual(reloaded.connections[kw], [Connection(destination: url, sourceOutput: .main)])
        XCTAssertEqual(reloaded.object(kw)?.withSpace, true, "defaults are kept when updating")

        let recorder = Recorder()
        var config = Config()
        config.workflowDirectories = [folder.path]
        let engine = Engine(config: config, system: recorder, supportDirectory: folder.appendingPathComponent("support"))
        engine.appFolders = []
        engine.reloadWorkflows()
        let results = await engine.results(for: "hi there")
        let item = try XCTUnwrap(results.first)
        XCTAssertEqual(item.title, "Say there")
        await engine.perform(item).1?.value
        XCTAssertEqual(recorder.opened.map(\.absoluteString), ["https://example.com/?q=there"])
    }

    func testSaveKeepsSymlinkedInfoPlist() throws {
        var doc = try WorkflowDocument.create(in: folder, name: "Linked")
        let plist = doc.directory.appendingPathComponent("info.plist")
        let target = folder.appendingPathComponent("elsewhere.plist")
        try FileManager.default.moveItem(at: plist, to: target)
        try FileManager.default.createSymbolicLink(at: plist, withDestinationURL: target)

        doc.name = "Renamed"
        try doc.save()

        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: plist.path))
        XCTAssertEqual(try WorkflowDocument.load(from: doc.directory).name, "Renamed")
        let targetPlist = try PropertyListSerialization.propertyList(from: Data(contentsOf: target), format: nil) as? [String: Any]
        XCTAssertEqual(targetPlist?["name"] as? String, "Renamed")
    }

    func testRemoveObjectDropsItsConnectionsAndLayout() throws {
        var doc = try WorkflowDocument.create(in: folder, name: "x")
        let a = doc.addObject(type: "alfred.workflow.input.keyword", at: .zero)
        let b = doc.addObject(type: "alfred.workflow.action.script", at: .zero)
        let c = doc.addObject(type: "alfred.workflow.output.notification", at: .zero)
        doc.connect(from: a, to: b)
        doc.connect(from: b, to: c)
        doc.removeObject(b)
        XCTAssertEqual(doc.objects.map(\.uid).sorted(), [a, c].sorted())
        XCTAssertTrue(doc.connections.isEmpty)
        XCTAssertNil(doc.position(of: b))
    }

    func testRemovingConditionDropsItsConnection() throws {
        var doc = try WorkflowDocument.create(in: folder, name: "x")
        let cond = doc.addObject(type: "alfred.workflow.utility.conditional", at: .zero)
        let a = doc.addObject(type: "alfred.workflow.action.openurl", at: .zero)
        let b = doc.addObject(type: "alfred.workflow.action.openurl", at: .zero)
        doc.updateConfig(cond, ["conditions": [["uid": "C1", "matchstring": "a"], ["uid": "C2", "matchstring": "b"]]])
        doc.connect(from: cond, to: a, output: .condition(uid: "C1"))
        doc.connect(from: cond, to: b, output: .condition(uid: "C2"))
        doc.connect(from: cond, to: b)
        doc.updateConfig(cond, ["conditions": [["uid": "C2", "matchstring": "b"]]])
        XCTAssertEqual(doc.connections[cond], [
            Connection(destination: b, sourceOutput: .condition(uid: "C2")), Connection(destination: b, sourceOutput: .main),
        ])
    }

    func testPreservesUnknownKeys() throws {
        let dir = folder.appendingPathComponent("wf")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let plist: [String: Any] = ["name": "Old", "readme": "keep me", "objects": [[String: Any]](), "connections": [String: Any]()]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: dir.appendingPathComponent("info.plist"))
        var doc = try WorkflowDocument.load(from: dir)
        doc.name = "New"
        try doc.save()
        let data = try Data(contentsOf: dir.appendingPathComponent("info.plist"))
        let saved = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(saved["readme"] as? String, "keep me")
        XCTAssertEqual(saved["name"] as? String, "New")
    }
}
