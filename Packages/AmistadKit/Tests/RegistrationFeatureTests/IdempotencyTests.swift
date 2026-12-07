import AmistadCore
import Foundation
import Testing
@testable import RegistrationFeature

/// Llaves de idempotencia en orden, fáciles de leer: la 1, la 2…
@MainActor
final class Keys {
    private(set) var made = 0

    func make() -> UUID {
        made += 1
        return Keys.key(made)
    }

    static func key(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", number))!
    }
}

private let twoPeople = RegistrationRequest(
    quote: QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: ["p_1", "p_2"]),
    expectedTotal: 50000,
    payment: .payLater(.cash)
)

@MainActor
@Suite("Registro: la llave de idempotencia")
struct IdempotencyTests {
    @Test func aRetryAfterAFailureRepeatsTheKey() async throws {
        let repository = FakeRegistrationRepository(upcoming: [], failing: true)
        let keys = Keys()
        let register = RegisterForEvent(repository: repository, makeKey: keys.make)

        await #expect(throws: AppError(.offline)) { try await register(twoPeople) }
        await repository.setFailure(nil)
        let outcome = try await register(twoPeople)

        #expect(await repository.registerRequests.map(\.key) == [Keys.key(1), Keys.key(1)])
        guard case .registered = outcome else {
            Issue.record("Debía registrar")
            return
        }
    }

    @Test func anAnswerSpendsTheKey() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        await repository.enqueue(.holdExpired)
        let keys = Keys()
        let register = RegisterForEvent(repository: repository, makeKey: keys.make)

        #expect(try await register(twoPeople) == .holdExpired)
        _ = try await register(twoPeople)
        _ = try await register(twoPeople)

        #expect(await repository.registerRequests.map(\.key) == [Keys.key(1), Keys.key(2), Keys.key(3)])
    }

    @Test func otherDataGetsANewKey() async throws {
        let repository = FakeRegistrationRepository(failing: true)
        let keys = Keys()
        let register = RegisterForEvent(repository: repository, makeKey: keys.make)
        let otherTotal = RegistrationRequest(quote: twoPeople.quote, expectedTotal: 60000, payment: twoPeople.payment)

        await #expect(throws: AppError.self) { try await register(twoPeople) }
        await #expect(throws: AppError.self) { try await register(otherTotal) }
        await #expect(throws: AppError.self) { try await register(otherTotal) }

        // La API rechaza una llave repetida con otros datos: el total nuevo lleva la suya, y esa se repite.
        #expect(await repository.registerRequests.map(\.key) == [Keys.key(1), Keys.key(2), Keys.key(2)])
    }

    @Test func cancellingFollowsTheSameRules() async throws {
        let repository = FakeRegistrationRepository(failing: true)
        let keys = Keys()
        let cancel = CancelRegistration(repository: repository, makeKey: keys.make)

        await #expect(throws: AppError.self) { try await cancel("r_1") }
        await repository.setFailure(nil)
        _ = try await cancel("r_1")
        _ = try await cancel("r_1")
        _ = try await cancel("r_2")

        #expect(await repository.cancelRequests.map(\.key) == [Keys.key(1), Keys.key(1), Keys.key(2), Keys.key(3)])
        #expect(await repository.cancelRequests.map(\.id) == ["r_1", "r_1", "r_1", "r_2"])
    }
}

@Suite("Registro: cómo se puede pagar")
struct PaymentOptionsTests {
    private func quote(
        total: Int? = 50000,
        deposit: Int = 0,
        methods: [PaymentMethod],
        payLater: Bool
    ) -> RegistrationQuote {
        RegistrationQuote(lines: [], total: total, deposit: deposit, paymentMethods: methods, payLaterAllowed: payLater,
                          payBy: nil, placesLeft: nil, open: true)
    }

    @Test func freeWhenNothingIsCharged() {
        #expect(quote(total: 0, methods: [.card], payLater: false).paymentOptions == [.free])
        #expect(quote(methods: [], payLater: false).paymentOptions == [.free], "Sin formas de pago el evento es gratuito")
        #expect(quote(total: nil, methods: [.card], payLater: true).paymentOptions == [], "Sin precio vigente, nada")
    }

    @Test func payLaterAtTheChurchOrByCard() {
        #expect(quote(methods: [.card, .cash, .terminal], payLater: true).paymentOptions
            == [.payLater(.cash), .payLater(.terminal), .card])
        #expect(quote(methods: [.cash], payLater: false).paymentOptions == [], "Sin apartar, solo con tarjeta")
        #expect(quote(methods: [.card, .cash], payLater: false).paymentOptions == [.card])
    }

    @Test func aDepositIsAlwaysByCard() {
        #expect(quote(deposit: 10000, methods: [.card, .cash], payLater: true).paymentOptions
            == [.depositByCard(.cash), .card])
        #expect(quote(deposit: 10000, methods: [.cash], payLater: true).paymentOptions == [], "Sin tarjeta no hay anticipo")
        #expect(RegistrationPayment.depositByCard(.cash).needsCard)
        #expect(RegistrationPayment.card.needsCard)
        #expect(!RegistrationPayment.payLater(.cash).needsCard)
        #expect(!RegistrationPayment.free.needsCard)
    }
    @Test func eventRulesSayWhenTheAppCannotTakeThePayment() {
        func rules(_ methods: [PaymentMethod], payLater: Bool = false, payBy: Date? = Sample.date("2026-12-16T06:00:00Z"),
                   deposit: DepositType = .none, adult: Int = 25000) -> EventRules {
            EventRules(
                registration: Event.retreat.rules.registration,
                payment: PaymentRules(methods: methods, payLater: PayLaterRules(enabled: payLater, payBy: payBy, deposit: deposit)),
                pricing: PricingRules(badge: nil, tiers: [PriceTier(
                    id: "t", label: LocalizedText(es: "General"), amount: adult, current: true, kind: .regular,
                    channel: .any, ageMin: nil, ageMax: nil
                )]),
                display: Event.retreat.rules.display
            )
        }
        let now = Sample.now
        #expect(rules([]).inAppPaymentBlock(cardAvailable: false, now: now) == nil, "Gratis")
        #expect(rules([.cash], adult: 0).inAppPaymentBlock(cardAvailable: false, now: now) == nil, "Sin costo ahora")
        #expect(rules([.cash], payLater: true).inAppPaymentBlock(cardAvailable: false, now: now) == nil)
        #expect(rules([.cash]).inAppPaymentBlock(cardAvailable: false, now: now) == .payAtChurch)
        #expect(rules([.cash], payLater: true, deposit: .percent).inAppPaymentBlock(cardAvailable: false, now: now) == .payAtChurch)
        #expect(rules([.cash], payLater: true, payBy: Sample.date("2026-12-01T00:00:00Z")).inAppPaymentBlock(cardAvailable: false, now: now)
            == .payLaterClosed)
        // Como la API: se aparta solo antes de la hora límite, no en la hora misma.
        #expect(rules([.cash], payLater: true, payBy: now).inAppPaymentBlock(cardAvailable: false, now: now) == .payLaterClosed)
        #expect(rules([.cash], payLater: true, payBy: now.addingTimeInterval(1)).inAppPaymentBlock(cardAvailable: false, now: now) == nil)
        #expect(rules([.card, .cash]).inAppPaymentBlock(cardAvailable: false, now: now) == .needsCard)
        #expect(rules([.card, .cash], payLater: true, deposit: .fixed).inAppPaymentBlock(cardAvailable: false, now: now) == .needsCard)
        #expect(rules([.card, .cash], payLater: true, deposit: .fixed).inAppPaymentBlock(cardAvailable: true, now: now) == nil)
    }
}
