# Free and Pro

ShowDeck ships as **one free app** with a one-time in-app purchase,
**ShowDeck Pro**. Apple steers developers to this setup rather than separate
"Lite" and paid apps (App Review guideline 4.3 on near-duplicate apps), and it
means a show someone builds while trying the app keeps working when they upgrade.

| | Free | Pro |
| --- | --- | --- |
| Connect to every supported console | ✓ | ✓ |
| Faders, mutes, buttons, meters | First 8 strips per page | Every strip |
| Processing (EQ, gate, compressor, filters) | View only | Edit |
| Routing | View only | Repatch |
| Cues, custom layer, key panels, two panes | ✓ | ✓ |
| Banner on the Devices and Cues tabs | Yes (never on the Desk) | No |

The limits live in `ShowDeck/Store.swift` (`freeStripLimit`) and the views
that check `store.isPro`.

## App Store Connect, step by step

1. **Agreements.** Business › Agreements: the **Paid Apps** agreement must be
   active, with banking and tax filled in. In-app purchases need it even though
   the app itself is free.
2. **App price.** Your app › Pricing and Availability › Price: **Free**.
3. **Create the purchase.** Your app › Monetization › In-App Purchases › +:
   - Type **Non-Consumable**
   - Reference name `ShowDeck Pro`, Product ID `com.lighting.showdeck.pro`
     (it must match `Store.proID` exactly)
   - Price: your choice (the test file uses $19.99)
   - Localization: the display name and description from `listing.md`
   - Review screenshot: the paywall; review note from `listing.md`
   - Family Sharing: optional (on lets a family share one purchase)
4. **Attach it to the version.** Your first in-app purchase has to be submitted
   with an app version: on the version page, under **In-App Purchases and
   Subscriptions**, add ShowDeck Pro, then submit the version.
5. **App Privacy.** Unchanged: "No, we do not collect data from this app." The
   banner is a house ad for Pro, not an ad network, and purchases go through Apple.

## Testing the purchase

- **In Xcode / the simulator:** Product › Scheme › Edit Scheme › Run › Options ›
  StoreKit Configuration › `ShowDeck.storekit`. Purchases are fake and instant.
  Debug › StoreKit › Manage Transactions lets you refund or delete one to see
  the free version again.
- **In TestFlight:** purchases use the sandbox and cost nothing. The product
  must exist in App Store Connect (step 3) for TestFlight to find it; it can
  take an hour or so to appear after you create it.

## Ads from an ad network (optional, later)

The banner today promotes Pro and nothing else. To earn from network ads you
would add Google AdMob (or similar) in that banner's place. That needs:

- an AdMob account and an app ID / banner unit ID from it;
- the Google Mobile Ads package added to the Xcode project;
- `GADApplicationIdentifier` and the SKAdNetwork IDs in the Info settings;
- a consent prompt for the EU/UK (Google's UMP), and Apple's tracking prompt
  (`NSUserTrackingUsageDescription`) if ads are personalised;
- App Privacy answers changed to declare the data the ad SDK collects.

Send the AdMob IDs and it can be wired into `AdBanner` in
`ShowDeck/Views/ProViews.swift` without touching the rest.
