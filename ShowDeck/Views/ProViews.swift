import ShowKit
import SwiftUI

/// What Show Deck Pro adds, and the button to buy it.
struct PaywallView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    private struct Feature: Identifiable {
        let symbol: String
        let title: String
        let detail: String
        var id: String { title }
    }

    private let features = [
        Feature(symbol: "slider.vertical.3", title: "Every channel", detail: "All strips on every page, not just the first \(Store.freeStripLimit)."),
        Feature(symbol: "dial.medium", title: "Edit processing", detail: "Drag EQ curves, compressors, gates and filters, and turn the knobs."),
        Feature(symbol: "arrow.triangle.branch", title: "Repatch routing", detail: "Change inputs and outputs from the routing pages."),
        Feature(symbol: "rectangle.slash", title: "No ads", detail: "The banner goes for good."),
        Feature(symbol: "checkmark.seal", title: "Pay once", detail: "A one-time purchase for your Apple ID, on iPhone and iPad.")
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 8) {
                    Image(systemName: "star.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(Color.accentColor)
                    Text("Show Deck Pro")
                        .font(.largeTitle.bold())
                    Text("You've seen it talk to your console. Pro unlocks the rest.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 12)

                VStack(alignment: .leading, spacing: 16) {
                    ForEach(features) { feature in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: feature.symbol)
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title).font(.headline)
                                Text(feature.detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: 460, alignment: .leading)

                if store.isPro {
                    Label("Pro is unlocked. Thank you!", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.green)
                } else {
                    VStack(spacing: 10) {
                        Button {
                            Task { await store.purchase() }
                        } label: {
                            Group {
                                if store.isPurchasing {
                                    ProgressView()
                                } else if let product = store.product {
                                    Text("Unlock Pro · \(product.displayPrice)")
                                } else {
                                    Text("Unlock Pro")
                                }
                            }
                            .font(.headline)
                            .frame(maxWidth: 420, minHeight: 30)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isPurchasing)

                        Button("Restore Purchases") {
                            Task { await store.restore() }
                        }
                        .disabled(store.isPurchasing)

                        if let message = store.message {
                            Text(message)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                }

                Text("Your devices, cues and layouts stay exactly as they are when you upgrade.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(store.isPro ? "Done" : "Not now") { dismiss() }
            }
        }
        .task {
            if store.product == nil { await store.loadProduct() }
        }
    }
}

/// The free version's ad: a banner for Pro, shown on the Devices and Cues
/// tabs only, never over the Desk where a stray tap could move a fader.
///
/// It's a house ad (no ad network), so there's no tracking and nothing to
/// declare beyond the in-app purchase. To run network ads instead, put an
/// AdMob banner here; see docs/app-store/free-and-pro.md.
struct AdBanner: View {
    @Environment(Store.self) private var store
    @Environment(\.openPaywall) private var openPaywall

    var body: some View {
        if !store.isPro {
            Button {
                openPaywall()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "star.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Show Deck Pro")
                            .font(.subheadline.weight(.semibold))
                        Text("Every channel, editable EQ and routing, no ads.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(store.product?.displayPrice ?? "Upgrade")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: 728)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .topTrailing) {
                    Text("AD")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.25), in: RoundedRectangle(cornerRadius: 3))
                        .padding(5)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .accessibilityLabel("Show Deck Pro: every channel, editable EQ and routing, no ads")
        }
    }
}

/// Stands in for the strips the free version holds back on a page.
struct LockedStripsTile: View {
    @Environment(Store.self) private var store
    @Environment(\.openPaywall) private var openPaywall
    let count: Int

    var body: some View {
        Button {
            openPaywall()
        } label: {
            VStack(spacing: 10) {
                Image(systemName: "lock.fill")
                    .font(.title2)
                Text("+\(count) more")
                    .font(.headline)
                Text("Unlock with Pro")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 96)
            .frame(maxHeight: .infinity)
            .padding(.vertical, 20)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(count) more strips. Unlock with Show Deck Pro.")
    }
}

/// A line saying something is view-only in the free version, with the way out.
struct ProLockNote: View {
    @Environment(Store.self) private var store
    @Environment(\.openPaywall) private var openPaywall
    let text: String

    var body: some View {
        Button {
            openPaywall()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                Text(text)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text("Pro")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
    }
}
