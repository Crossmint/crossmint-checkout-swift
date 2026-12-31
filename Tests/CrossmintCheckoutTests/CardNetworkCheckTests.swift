//
//  CardNetworkCheckTests.swift
//  CrossmintCheckoutTests
//
//  Created by Tomás Martins on 12/30/26.
//

import Foundation
import Testing
@testable import CrossmintCheckout

private let NOW = Date(timeIntervalSince1970: 1_900_000_000)

private enum Reply: Sendable {
    case answer(Int, String)
    case noConnection

    static let active = answer(200, #"{"status":"active","rail":"agentic-token","provider":"agentpay"}"#)
    static let pending = answer(200, #"{"status":"verification_required","rail":"agentic-token","provider":"agentpay"}"#)
    static let redirect = nextAction(#"{"type":"redirect","uri":"https://bank.example.com/check","uri_type":"WEB_URI"}"#)

    static func nextAction(_ json: String) -> Reply {
        answer(200, #"{"status":"verification_required","next_action":\#(json)}"#)
    }

    static func refused(_ status: Int, _ type: String) -> Reply {
        answer(status, #"{"type":"\#(type)","title":"Refused","detail":"Refused","status":\#(status)}"#)
    }
}

@MainActor
private final class Bank {
    private struct Sleeper {
        let id: UUID
        let wakesAt: Date
        let caller: CheckedContinuation<Void, any Error>
    }

    private(set) var requests: [URLRequest] = []
    private(set) var openedPages: [URL] = []
    private(set) var checkClosedThePage = false
    var sleeperCount: Int { sleepers.count }
    var pageIsOpen: Bool { page != nil }

    private let time = LockedValue(NOW)
    private let pageError: CardNetworkCheckError?
    private var startReplies: [Reply]
    private var completeReplies: [Reply]
    private var page: CheckedContinuation<Result<Void, CardNetworkCheckError>, Never>?
    private var sleepers: [Sleeper] = []
    private var observers: [CheckedContinuation<Void, Never>] = []

    init(start: [Reply] = [.redirect], complete: [Reply] = [.pending], pageError: CardNetworkCheckError? = nil) {
        startReplies = start
        completeReplies = complete
        self.pageError = pageError
    }

    func run(isProduction: Bool = false, locale: CheckoutLocale? = nil) -> Task<CardNetworkCheckError?, Never> {
        let check = CardNetworkCheck(
            ticket: CardNetworkTicket(allowanceId: "alw-1", publicApiKey: "key-1", isProduction: isProduction),
            http: HTTPClient { try await self.reply(to: $0) },
            openPage: { page throws(CardNetworkCheckError) in try await self.open(page) },
            now: { [time] in time.value },
            sleep: { try await self.sleep($0) }
        )
        return Task {
            do throws(CardNetworkCheckError) {
                try await check.run(agentName: "Shopping Agent", locale: locale)
                return nil
            } catch {
                return error
            }
        }
    }

    func until(_ condition: (Bank) -> Bool) async {
        while !condition(self) {
            await withCheckedContinuation { observers.append($0) }
        }
    }

    func advance(by seconds: TimeInterval) {
        time.value += seconds
        let due = sleepers.filter { $0.wakesAt <= time.value }
        sleepers.removeAll { $0.wakesAt <= time.value }
        due.forEach { $0.caller.resume() }
    }

    func answerComplete(with reply: Reply) {
        completeReplies = [reply]
    }

    func closePage() {
        endPage(.success(()))
    }

    private func open(_ url: URL) async throws(CardNetworkCheckError) {
        openedPages.append(url)
        if let pageError { throw pageError }
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { page = $0; notify() }
        } onCancel: {
            Task { @MainActor in
                self.checkClosedThePage = self.pageIsOpen
                self.endPage(.failure(.cancelled))
            }
        }
        try result.get()
    }

    private func endPage(_ result: Result<Void, CardNetworkCheckError>) {
        page?.resume(returning: result)
        page = nil
    }

    private func sleep(_ seconds: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (caller: CheckedContinuation<Void, any Error>) in
                guard !Task.isCancelled else { return caller.resume(throwing: CancellationError()) }
                sleepers.append(Sleeper(id: id, wakesAt: time.value.addingTimeInterval(seconds), caller: caller))
                notify()
            }
        } onCancel: {
            Task { @MainActor in self.interrupt(id) }
        }
    }

    private func interrupt(_ id: UUID) {
        guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return }
        sleepers.remove(at: index).caller.resume(throwing: CancellationError())
    }

    private func reply(to request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        defer { notify() }
        let isStart = try jsonBody(of: request)["action"] as? String == "start"
        let reply = isStart ? next(&startReplies) : next(&completeReplies)
        guard case .answer(let status, let body) = reply else { throw URLError(.networkConnectionLost) }
        let url = try #require(request.url)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        return (Data(body.utf8), try #require(response))
    }

    private func next(_ replies: inout [Reply]) -> Reply {
        replies.count > 1 ? replies.removeFirst() : replies[0]
    }

    private func notify() {
        let waiting = observers
        observers = []
        waiting.forEach { $0.resume() }
    }
}

private func jsonBody(of request: URLRequest?) throws -> NSDictionary {
    let body = try #require(request?.httpBody)
    return try #require(JSONSerialization.jsonObject(with: body) as? NSDictionary)
}

@Test(arguments: [
    (.waitingForBuyer, .approved, .approved),
    (.waitingForBuyer, .pageClosed, .closedEarly),
    (.waitingForBuyer, .failed(.unsupported), .finished(.unsupported)),
    (.approved, .approved, .approved),
    (.approved, .pageClosed, .finished(nil)),
    (.approved, .failed(.notApproved), .approved),
    (.closedEarly, .approved, .finished(nil)),
    (.closedEarly, .pageClosed, .closedEarly),
    (.closedEarly, .failed(.unsupported), .finished(.unsupported)),
    (.finished(nil), .approved, .finished(nil)),
    (.finished(nil), .pageClosed, .finished(nil)),
    (.finished(nil), .failed(.notApproved), .finished(nil))
] as [(CardNetworkCheck.State, CardNetworkCheck.Event, CardNetworkCheck.State)])
func checkFollowsTheStateTable(
    state: CardNetworkCheck.State, event: CardNetworkCheck.Event, expected: CardNetworkCheck.State
) {
    #expect(state.after(event) == expected)
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
private struct CardNetworkCheckTests {
    @Test(arguments: [
        (false, "https://api.test.basistheory.com/agentic/allowances/alw-1/verify"),
        (true, "https://api.basistheory.com/agentic/allowances/alw-1/verify")
    ])
    func sendsOnlyTheFieldsOfEachAction(isProduction: Bool, url: String) async throws {
        let bank = Bank(complete: [.active])
        let run = bank.run(isProduction: isProduction, locale: .ptPT)
        await bank.until { $0.requests.count == 2 && $0.pageIsOpen }
        bank.closePage()

        #expect(await run.value == nil)
        for request in bank.requests {
            #expect(request.httpMethod == "POST")
            #expect(request.url?.absoluteString == url)
            #expect(request.allHTTPHeaderFields == ["BT-API-KEY": "key-1", "Content-Type": "application/json"])
        }
        #expect(try jsonBody(of: bank.requests.first) == [
            "rail": "agentic-token",
            "provider": "agentpay",
            "action": "start",
            "display_name": "Shopping Agent",
            "device_context": ["language_code": "pt-PT", "time_zone": TimeZone.current.identifier]
        ])
        #expect(try jsonBody(of: bank.requests.last) == [
            "rail": "agentic-token", "provider": "agentpay", "action": "complete"
        ])
    }

    @Test func deviceLanguageHasNoUnderscore() async throws {
        let bank = Bank(start: [.active])
        #expect(await bank.run().value == nil)

        let device = try jsonBody(of: bank.requests.first)["device_context"] as? [String: String]
        #expect(device?["language_code"]?.contains("_") == false)
    }

    @Test func approvedCheckSucceedsWhenTheBuyerClosesThePage() async {
        let bank = Bank(complete: [.active])
        let run = bank.run()
        await bank.until { $0.requests.count == 2 && $0.pageIsOpen }
        bank.closePage()

        #expect(await run.value == nil)
        #expect(bank.openedPages.map(\.absoluteString) == ["https://bank.example.com/check"])
        #expect(!bank.checkClosedThePage)
    }

    @Test func approvalCanArriveAfterThePageCloses() async {
        let bank = Bank()
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 && $0.pageIsOpen }
        bank.closePage()
        await bank.until { $0.sleeperCount == 2 }
        bank.answerComplete(with: .active)
        bank.advance(by: 2)

        #expect(await run.value == nil)
    }

    @Test func closedPageWithNoApprovalEndsAfterTenSeconds() async {
        let bank = Bank()
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 && $0.pageIsOpen }
        bank.closePage()
        await bank.until { $0.sleeperCount == 2 }
        bank.advance(by: 9)
        await bank.until { $0.sleeperCount == 2 }
        bank.advance(by: 1)

        #expect(await run.value == .notApproved)
    }

    @Test func lostConnectionAfterThePageClosesIsAFailure() async {
        let bank = Bank()
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 && $0.pageIsOpen }
        bank.closePage()
        await bank.until { $0.sleeperCount == 2 }
        bank.answerComplete(with: .noConnection)
        for _ in 1...4 {
            await bank.until { $0.sleeperCount == 2 }
            bank.advance(by: 10)
        }

        #expect(await run.value == .failed(HTTPFailure(transportError: URLError(.networkConnectionLost))))
    }

    @Test func approvalCanArriveAtTheLastQuestion() async {
        let bank = Bank()
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 && $0.pageIsOpen }
        bank.closePage()
        await bank.until { $0.sleeperCount == 2 }
        bank.answerComplete(with: .active)
        bank.advance(by: 10)

        #expect(await run.value == nil)
    }

    @Test(arguments: [
        (.refused(422, "PROVIDER_VERIFICATION_FAILED"), .notApproved),
        (.refused(400, "VERIFICATION_STATE_INVALID"), .notApproved),
        (.redirect, .notApproved),
        (.refused(404, "ALLOWANCE_NOT_FOUND"), .unsupported),
        (.nextAction(#"{"type":"otp"}"#), .unsupported),
        (.answer(200, "<html>"), .unsupported)
    ] as [(Reply, CardNetworkCheckError)])
    func refusalClosesThePage(reply: Reply, expected: CardNetworkCheckError) async {
        let bank = Bank()
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 && $0.pageIsOpen }
        bank.answerComplete(with: reply)
        bank.advance(by: 2)

        #expect(await run.value == expected)
        #expect(bank.checkClosedThePage)
    }

    @Test(arguments: [
        .noConnection,
        .refused(503, "UNAVAILABLE"),
        .refused(409, "ALLOWANCE_VERIFICATION_IN_PROGRESS"),
        .refused(429, "TOO_MANY_REQUESTS")
    ] as [Reply])
    func pollingContinuesAfterATemporaryFailure(reply: Reply) async {
        let bank = Bank(complete: [reply])
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 && $0.pageIsOpen }
        bank.answerComplete(with: .active)
        bank.advance(by: 2)
        await bank.until { $0.requests.count == 3 }
        bank.closePage()

        #expect(await run.value == nil)
    }

    @Test(arguments: [
        (nil, 300),
        (#""2030-03-17T17:48:40Z""#, 120),
        (#""2030-03-17T17:46:39Z""#, 300),
        (#""soon""#, 300)
    ] as [(String?, TimeInterval)])
    func checkEndsAtItsTimeLimit(expiresAt: String?, limit: TimeInterval) async {
        let bank = Bank(start: [.nextAction(
            #"{"type":"redirect","uri":"https://bank.example.com/check","expires_at":\#(expiresAt ?? "null")}"#
        )])
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 && $0.pageIsOpen }
        bank.advance(by: limit - 1)
        await bank.until { $0.sleeperCount == 1 }
        bank.advance(by: 2)

        #expect(await run.value == .notApproved)
        #expect(bank.checkClosedThePage)
    }

    @Test func suspendedAppStillGetsTheApproval() async {
        let bank = Bank()
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 && $0.pageIsOpen }
        bank.answerComplete(with: .noConnection)
        bank.advance(by: 3600)
        await bank.until { $0.sleeperCount == 1 }
        bank.answerComplete(with: .active)
        bank.advance(by: 2)
        await bank.until { $0.requests.count == 4 }
        bank.closePage()

        #expect(await run.value == nil)
    }

    @Test func lostConnectionAtTheTimeLimitIsAFailure() async {
        let bank = Bank()
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 && $0.pageIsOpen }
        bank.answerComplete(with: .noConnection)
        for _ in 1...4 {
            await bank.until { $0.sleeperCount == 1 }
            bank.advance(by: 3600)
        }

        #expect(await run.value == .failed(HTTPFailure(transportError: URLError(.networkConnectionLost))))
        #expect(bank.checkClosedThePage)
    }

    @Test func pageThatCannotOpenEndsTheCheck() async {
        #expect(await Bank(pageError: .couldNotOpenPage).run().value == .couldNotOpenPage)
    }

    @Test(arguments: [.pending, .active] as [Reply])
    func cancellingClosesThePage(complete: Reply) async {
        let bank = Bank(complete: [complete])
        let run = bank.run()
        await bank.until { $0.requests.count == 2 && $0.pageIsOpen }
        run.cancel()

        #expect(await run.value == .cancelled)
        #expect(bank.checkClosedThePage)
    }

    @Test func cancellingAfterThePageClosesEndsTheCheck() async {
        let bank = Bank()
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 && $0.pageIsOpen }
        bank.closePage()
        await bank.until { $0.sleeperCount == 2 }
        run.cancel()

        #expect(await run.value == .cancelled)
    }

    @Test func cancellingBeforeThePageOpensNothing() async {
        let bank = Bank(start: [.noConnection])
        let run = bank.run()
        await bank.until { $0.sleeperCount == 1 }
        run.cancel()

        #expect(await run.value == .cancelled)
        #expect(bank.openedPages.isEmpty)
    }

    @Test(arguments: [
        ([.active], nil),
        ([.noConnection, .refused(503, "UNAVAILABLE"), .refused(409, "ALLOWANCE_VERIFICATION_IN_PROGRESS"), .active], nil),
        (Array(repeating: .refused(503, "UNAVAILABLE"), count: 4), .failed(HTTPFailure(status: 503, code: "UNAVAILABLE", message: "HTTP 503"))),
        ([.refused(422, "PROVIDER_VERIFICATION_FAILED")], .notApproved),
        ([.refused(422, "VERIFICATION_NOT_SUPPORTED")], .unsupported),
        ([.refused(400, "VALIDATION_ERROR")], .unsupported),
        ([.answer(401, "")], .unsupported),
        ([.answer(200, "<html>")], .unsupported),
        ([.answer(200, #"{"status":"paused"}"#)], .unsupported),
        ([.pending], .unsupported),
        ([.nextAction(#"{"type":"passkey_session","embed":{}}"#)], .unsupported),
        ([.nextAction(#"{"type":"redirect"}"#)], .unsupported)
    ] as [([Reply], CardNetworkCheckError?)])
    func startOpensNothingWithoutAPage(replies: [Reply], expected: CardNetworkCheckError?) async {
        let bank = Bank(start: replies)
        let run = bank.run()
        for _ in replies.dropFirst() {
            await bank.until { $0.sleeperCount == 1 }
            bank.advance(by: 2)
        }

        #expect(await run.value == expected)
        #expect(bank.openedPages.isEmpty)
    }
}
