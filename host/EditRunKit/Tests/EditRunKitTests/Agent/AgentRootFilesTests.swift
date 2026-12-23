import Testing
import Foundation
import AgentKit
@testable import EditRunKit

/// What the agent may do with a project's root files, and what Undo takes back.
@MainActor @Suite struct AgentRootFilesTests {
    private static let before = Data("<plist><dict/></plist>".utf8)
    private static let icon = Data([0x89, 0x50, 0x4E, 0x47])
    private static let written = "<plist><dict><key>Mine</key><true/></dict></plist>"

    private struct Outcome {
        let store: ProjectStore
        let project: Project
        let chat: AgentChat
        let backend: ScriptedBackend

        func read(_ file: ProjectRootFile) throws -> Data? { try store.readRootFile(file, in: project.id) }
    }

    /// One request that writes all three root files over a project that has them.
    private func request(editsEntitlements: Bool) async throws -> Outcome {
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("AgentRoot-\(UUID().uuidString)"),
                                 rootFiles: ProjectRootFile.agentRootFiles(editsEntitlements: editsEntitlements))
        let project = try store.create(name: "Habits")
        for file in ProjectRootFile.allCases {
            try store.writeRootFile(file, file == .appIcon ? Self.icon : Self.before, in: project.id)
        }
        let writes = ProjectRootFile.allCases.map { file in
            let json = #"{"name":"\#(file.rawValue)","contents":"\#(Self.written)"}"#
            return ContentBlock.toolUse(id: file.rawValue, name: "write_file", input: try? JSONValue.parse(json), rawInput: json)
        }
        let backend = ScriptedBackend([
            .turn(AgentTurn(content: writes, stopReason: .toolUse, usage: TokenUsage(), servedModel: "claude-opus-5-5")),
            .turn(AgentTurn(content: [.toolUse(id: "b", name: "build", input: try? JSONValue.parse("{}"), rawInput: "{}")],
                            stopReason: .toolUse, usage: TokenUsage(), servedModel: "claude-opus-5-5")),
            .turn(AgentTurn(content: [.text("Done.")], stopReason: .endTurn, usage: TokenUsage(), servedModel: "claude-opus-5-5")),
        ])
        let chat = AgentChat(store: store, projectID: project.id, builder: SucceedingBuilder(), isKnownSymbol: { _ in true },
                             backend: { _ in backend }, prompt: AppwrightPrompt.config)
        _ = try await chat.send("set the plist", model: "claude-opus-5-5")
        return Outcome(store: store, project: project, chat: chat, backend: backend)
    }

    @Test(arguments: [false, true]) func theAgentWritesThePlistButNeverTheIcon(editsEntitlements: Bool) async throws {
        let done = try await request(editsEntitlements: editsEntitlements)
        #expect(try done.read(.infoPlist) == Data(Self.written.utf8))
        #expect(try done.read(.appIcon) == Self.icon)
        #expect(try done.read(.entitlements) == (editsEntitlements ? Data(Self.written.utf8) : Self.before))
    }

    /// Undo keeps no copy of what it replaces, so it takes back only what the agent can edit; the user's later changes
    /// to the rest stay.
    @Test(arguments: [false, true]) func undoTakesBackOnlyWhatTheAgentCanEdit(editsEntitlements: Bool) async throws {
        let done = try await request(editsEntitlements: editsEntitlements)
        let mine = Data("changed since".utf8)
        try done.store.writeRootFile(.entitlements, mine, in: done.project.id)
        try done.store.deleteRootFile(.appIcon, in: done.project.id)
        try done.chat.undo()
        #expect(try done.read(.infoPlist) == Self.before)
        #expect(try done.read(.entitlements) == (editsEntitlements ? Self.before : mine))
        #expect(try done.read(.appIcon) == nil)
    }

    /// Restoring a checkpoint is also how an import is undone, so it covers the files the agent can't edit too.
    @Test(arguments: [false, true]) func restoringACheckpointBringsBackEveryRootFile(editsEntitlements: Bool) async throws {
        let done = try await request(editsEntitlements: editsEntitlements)
        let snapshots = AgentSnapshotStore(store: done.store, projectID: done.project.id)
        let beforeRequest = try #require(snapshots.list().first { $0.meta.kind == .agent })
        try done.store.writeRootFile(.entitlements, Data("changed since".utf8), in: done.project.id)
        try done.store.deleteRootFile(.appIcon, in: done.project.id)
        _ = try snapshots.restore(id: beforeRequest.id)
        #expect(try done.read(.infoPlist) == Self.before)
        #expect(try done.read(.entitlements) == Self.before)
        #expect(try done.read(.appIcon) == Self.icon)
    }

    @Test func onlyThePlistIsEditableForNow() {
        let rootFiles = ProjectRootFile.agentRootFiles()
        #expect(rootFiles.map(\.name) == ProjectRootFile.allCases.map(\.rawValue))
        #expect(rootFiles.filter(\.isAgentEditable).map(\.name) == ["Info.plist"])
    }
}

private struct SucceedingBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}
