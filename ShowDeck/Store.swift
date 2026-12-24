import ShowKit
import StoreKit
import SwiftUI

/// Show Deck Pro: one non-consumable in-app purchase that removes the ads and
/// unlocks everything. The free app is the same app with limits, so a show
/// built while trying it keeps working after upgrading.
///
/// Free:  every console connects; faders, mutes and buttons on the first
///        `freeStripLimit` strips of each page; processing and routing can be
///        looked at but not changed; a banner on the Devices and Cues tabs
///        (never on the Desk).
/// Pro:   all strips, editing processing and routing, no banner.
@MainActor
@Observable
final class Store {
    /// The product ID to create in App Store Connect (In-App Purchases → Non-Consumable).
    static let proID = "com.lighting.showdeck.pro"
    /// Strips per page in the free version.
    static let freeStripLimit = 8

    private(set) var isPro: Bool
    private(set) var product: Product?
    private(set) var isPurchasing = false
    /// A short message for the paywall (pending approval, nothing to restore, an error).
    var message: String?

    private static let cacheKey = "proUnlocked"
    @ObservationIgnored private var updates: Task<Void, Never>?

    init() {
        // Remembered, so Pro owners don't see a banner flash while StoreKit answers.
        isPro = UserDefaults.standard.bool(forKey: Self.cacheKey)
        updates = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                await self?.handle(result)
            }
        }
        Task { [weak self] in
            await self?.refresh()
            await self?.loadProduct()
        }
    }

    /// The strips a page shows: all of them with Pro, else the first few.
    func visible(_ strips: [Strip]) -> [Strip] {
        isPro ? strips : Array(strips.prefix(Self.freeStripLimit))
    }

    /// How many strips on a page are held back by the free version.
    func hidden(_ strips: [Strip]) -> Int {
        isPro ? 0 : max(0, strips.count - Self.freeStripLimit)
    }

    func loadProduct() async {
        do {
            product = try await Product.products(for: [Self.proID]).first
            productError = product == nil
                ? "Show Deck Pro isn't on sale yet (the App Store doesn't know \(Self.proID)). Try again later."
                : nil
        } catch {
            product = nil
            productError = "The App Store isn't answering (\(error.localizedDescription)). Check the connection and try again."
        }
    }

    /// Why `product` is nil, after the last `loadProduct`.
    private var productError: String?

    /// Reads what this Apple ID owns. Works offline from StoreKit's own cache.
    func refresh() async {
        var owned = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.productID == Self.proID, transaction.revocationDate == nil {
                owned = true
            }
        }
        setPro(owned)
    }

    func purchase() async {
        message = nil
        if product == nil { await loadProduct() }
        guard let product else {
            message = productError ?? "The App Store isn't answering. Check the connection and try again."
            return
        }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                await handle(verification)
                if !isPro { message = "The purchase couldn't be verified. Try Restore Purchases." }
            case .pending:
                message = "Waiting for approval (Ask to Buy). Pro unlocks as soon as it's approved."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func restore() async {
        message = nil
        isPurchasing = true
        defer { isPurchasing = false }
        try? await AppStore.sync()
        await refresh()
        if !isPro { message = "No Show Deck Pro purchase was found for this Apple ID." }
    }

    private func handle(_ result: VerificationResult<StoreKit.Transaction>) async {
        guard case .verified(let transaction) = result else { return }
        if transaction.productID == Self.proID {
            setPro(transaction.revocationDate == nil)
        }
        await transaction.finish()
    }

    private func setPro(_ owned: Bool) {
        guard owned != isPro else { return }
        isPro = owned
        UserDefaults.standard.set(owned, forKey: Self.cacheKey)
    }
}

// MARK: - Showing the paywall

private struct OpenPaywallKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    /// Shows the Pro paywall from wherever this is read.
    var openPaywall: () -> Void {
        get { self[OpenPaywallKey.self] }
        set { self[OpenPaywallKey.self] = newValue }
    }
}

/// Presents the paywall for the views inside it. Used at the root and at the
/// top of each sheet, because a sheet can't be presented from under another.
private struct PaywallHost: ViewModifier {
    @State private var showing = false

    func body(content: Content) -> some View {
        content
            .environment(\.openPaywall, { showing = true })
            .sheet(isPresented: $showing) {
                NavigationStack {
                    PaywallView()
                }
            }
    }
}

extension View {
    func paywallHost() -> some View {
        modifier(PaywallHost())
    }
}
