import Testing
import Foundation
@testable import EditRunKit

/// Another app's identity and prompt reach every consumer that used to hard-code Appwright's.
private let other = AgentIdentity(appName: "Other", linkScheme: "other", linkHost: "chat",
                                  backgroundTaskFallbackPrefix: "com.example.other.agent.", logSubsystem: "com.example.other",
                                  webUserAgent: "Other/2", keychainServicePrefix: "com.example.other")
private let otherPrompt = AgentPromptConfig(system: { webSearch, build in "OTHER web=\(webSearch) minOS=\(build.minOS ?? "-")" },
                                            buildUnavailableNote: " [no sdk]", noImagesLine: " [no images]", seedLead: "Change this app:")
private let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

private struct StubBuilder: AgentBuilding {
    func build(projectID: UUID) async -> AgentBuildResult { .succeeded }
}

/// Answers `https://ua.test/...` with the request's User-Agent as the body.
final class UserAgentEchoProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "ua.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((request.value(forHTTPHeaderField: "User-Agent") ?? "").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
private func project() throws -> (ProjectStore, Project) {
    let store = ProjectStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("Wiring-\(UUID().uuidString)"))
    return (store, try store.create(name: "T"))
}

private let textOnly = ModelMetadataTable.resolve(provider: .custom, id: "text-only")
private let hello = ScriptedBackend.Step.turn(AgentTurn(content: [.text("hi")], stopReason: .endTurn, usage: TokenUsage(), servedModel: "text-only"))

@MainActor @Suite struct AgentSettingsWiringTests {
    // MARK: Identity

    @Test func agentLinksUseTheIdentitysSchemeAndHost() throws {
        let url = AgentDeepLink.url(projectID: projectID, identity: other)
        #expect(url.absoluteString == "other://chat/\(projectID.uuidString)")
        #expect(AgentDeepLink.projectID(from: url, identity: other) == projectID)
        #expect(AgentDeepLink.projectID(from: AgentDeepLink.url(projectID: projectID), identity: other) == nil)
    }

    @Test func theRouterHandlesOnlyItsIdentitysLinks() {
        let router = AgentDeepLinkRouter(identity: other)
        #expect(!router.handle(AgentDeepLink.url(projectID: projectID)))
        #expect(router.handle(AgentDeepLink.url(projectID: projectID, identity: other)))
        #expect(router.request?.projectID == projectID)
    }

    @Test func notificationsLinkWithTheIdentitysScheme() throws {
        let policy = AgentNotificationPolicy(projectID: projectID, projectName: "T", identity: other)
        let note = try #require(policy.decide(.readyToTest, appIsForeground: false))
        #expect(note.deepLink == AgentDeepLink.url(projectID: projectID, identity: other))
    }

    @Test func runLinksUseTheIdentitysScheme() {
        let url = RunLink.url(projectID: projectID, identity: other)
        #expect(url.absoluteString == "other://run/\(projectID.uuidString)")
        #expect(RunLink.projectID(from: url, identity: other) == projectID)
        #expect(RunLink.projectID(from: RunLink.url(projectID: projectID), identity: other) == nil)
    }

    @Test func backgroundTasksFallBackToTheIdentitysPrefixButFollowTheBundle() {
        #expect(BackgroundIdentifiers.prefix(bundleID: nil, identity: other) == "com.example.other.agent.")
        #expect(BackgroundIdentifiers.prefix(bundleID: "com.example.other.ABCDE", identity: other) == "com.example.other.ABCDE.agent.")
    }

    @Test func theBackgroundNoteNamesTheIdentitysApp() {
        #expect(AgentBackgroundNote.text(for: .registrationRefused, identity: other)
            == "Background runs aren't available with this install. Keep Other open while the agent works.")
        #expect(AgentBackgroundNote.text(for: .available, identity: other) == nil)
    }

    @Test func assetDownloadsSendTheIdentitysUserAgent() async throws {
        let fetcher = URLSessionAssetFetcher(identity: other, configure: { $0.protocolClasses = [UserAgentEchoProtocol.self] })
        let hop = try await fetcher.get(URL(string: "https://ua.test/a.png")!, maxBytes: 1024)
        guard case .body(_, _, _, let chunks, _) = hop else { Issue.record("expected a body"); return }
        var body = Data()
        for try await chunk in chunks { body.append(chunk) }
        #expect(String(decoding: body, as: UTF8.self) == "Other/2")
    }

    @Test func theRunnerKeepsTheIdentityItsContextGuardLogsUnder() throws {
        let (store, project) = try project()
        let executor = ProjectToolExecutor(store: store, projectID: project.id, builder: StubBuilder(), isKnownSymbol: { _ in true })
        #expect(AgentRunner(backend: ScriptedBackend([]), executor: executor, model: .opus, identity: other).identity == other)
        #expect(AgentRunner(backend: ScriptedBackend([]), executor: executor, model: .opus).identity == AgentIdentity())
    }

    // MARK: Prompt

    @Test func thePrefixUsesThePromptsSystemAndBuildNote() {
        let build = AgentPrompt.BuildContext(minOS: "18.0")
        #expect(AgentPrefix.current(webSearch: true, build: build, prompt: otherPrompt).system == "OTHER web=true minOS=18.0")
        #expect(AgentPrefix.current(webSearch: false, buildAvailable: false, prompt: otherPrompt).system == "OTHER web=false minOS=- [no sdk]")
    }

    @Test func aSeededRunOpensWithThePromptsLead() async throws {
        let (store, project) = try project()
        let executor = ProjectToolExecutor(store: store, projectID: project.id, builder: StubBuilder(), isKnownSymbol: { _ in true })
        let backend = ScriptedBackend([hello])
        await AgentRunner(backend: backend, executor: executor, model: .opus, prompt: otherPrompt).run(prompt: "a counter")
        let first = try #require(backend.requests.first?.messages.first?.content.first)
        guard case .text(let text) = first else { Issue.record("expected text"); return }
        #expect(text.hasPrefix("Change this app:\n\na counter\n\n"))
    }

    @Test func aChatUsesItsPromptForNewThreadsAndModelsWithoutImages() async throws {
        let (store, project) = try project()
        let backend = ScriptedBackend([hello])
        let chat = AgentChat(store: store, projectID: project.id, builder: StubBuilder(), isKnownSymbol: { _ in true },
                             backend: { _ in backend }, resolveModel: { _, _ in textOnly }, prompt: otherPrompt)
        _ = try await chat.send("hello", model: textOnly.id)
        #expect(backend.requests.first?.system == "OTHER web=false minOS=- [no images]")
    }
}
