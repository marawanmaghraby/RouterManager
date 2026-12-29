# Router Manager — Huawei HG630 V2 (iOS / SwiftUI)

A native iOS 16+ SwiftUI app built with clean MVVM architecture to manage a local **Huawei HG630 V2** router (`https://192.168.1.1`) without needing a Mac to compile — built automatically into an unsigned `RouterManager.ipa` via **GitHub Actions** and **XcodeGen**.

## Features

- **Huawei HG630 V2 Local HTTPS API**
  - Custom `URLSessionDelegate` trusting the router's self-signed TLS certificate for the configured local router IP (`192.168.1.1`).
  - Automatic `SessionID_R3` cookie handling and `<meta name="csrf_param">` / `<meta name="csrf_token">` extraction from `/` and `/html/advance.html` before every `POST` request.
  - Exact SHA-256 login hashing: `SHA256(username + Base64(SHA256_hex(rawPassword)) + csrf_param + csrf_token)`.
  - Anti-XSSI response sanitization stripping Huawei `/* ... */` and `while(1);` wrappers before JSON decoding.
- **Connected Devices Tab**
  - Pull-to-refresh list of online and offline clients from `/api/system/HostInfo` with live search and status filters.
  - One-tap **Block / Unblock** button next to each device (always preserving all existing MAC filter entries).
  - **Custom Nicknames** saved locally by MAC address in `UserDefaults`.
  - **Offline OUI Vendor Lookup** (Apple, Samsung, Xiaomi, OPPO/Realme, Huawei, LG, Intel, TP-Link, Sony, Dell, HP, Lenovo, and more) plus **"Private MAC"** detection for locally administered / randomized MAC addresses.
- **Access Control (Blacklist / Whitelist) Tab**
  - Switch between **SSID 1** (`WLANConfiguration.1.`) and **SSID 2** (`WLANConfiguration.2.`).
  - Switch between **Allow All**, **Blacklist**, and **Whitelist** modes via `/api/ntwk/wlanfilterone`.
  - **Whitelist Safety Guard** alert reminding you to include your own device's MAC address (including its Private Wi-Fi Address) before enabling Whitelist mode.
  - Swipe-to-delete entries, tap to edit custom nicknames, and **Add MAC Manually** (with live MAC validation, vendor/Private MAC preview, and quick-pick from discovered devices).
- **Secure Credential Storage**
  - Optional **Remember Me** stores your router password securely in the **iOS Keychain**.

## Project Structure

```text
RouterManager/
├── project.yml                         # XcodeGen project specification
├── Info.plist                          # Local Network & ATS permissions
├── .github/workflows/build-ipa.yml     # Automated unsigned IPA CI build (macos-15-intel)
├── Resources/Assets.xcassets/          # AppIcon & AccentColor
└── Sources/
    ├── App/RouterManagerApp.swift
    ├── Models/RouterModels.swift
    ├── Services/
    │   ├── HuaweiRouterAPI.swift
    │   ├── KeychainService.swift
    │   ├── NicknameStore.swift
    │   └── RouterSessionDelegate.swift
    ├── Utilities/
    │   ├── CryptoHelper.swift
    │   ├── HuaweiJSONSanitizer.swift
    │   └── MACAddressAnalyzer.swift
    ├── ViewModels/
    │   ├── AuthViewModel.swift
    │   └── RouterDashboardViewModel.swift
    └── Views/
        ├── AccessControlView.swift
        ├── AddMACSheet.swift
        ├── DevicesView.swift
        ├── LoginView.swift
        ├── MainTabView.swift
        ├── NicknameEditorSheet.swift
        └── SharedComponents.swift
```

## Building the Unsigned `.ipa` on GitHub Actions

1. Push this repository to GitHub with `main` as the default branch.
2. Open the **Actions** tab and run **Build Unsigned iOS IPA** (it also runs automatically on every push to `main`).
3. Download the **RouterManager-IPA** artifact containing `RouterManager.ipa`.
4. Sign and sideload `RouterManager.ipa` onto your iPhone/iPad using your signing certificate (e.g., Sideloadly, AltStore, SideStore, Feather, ESign, or TrollStore).
