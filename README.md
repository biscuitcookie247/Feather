# Feather

An iOS keyboard with autocorrect, swipe typing, GIFs, stickers, emoji and saved text. Lays itself out for iPhone Duo closed, open and sideways (split).

## Get the app file (.ipa)

1. Put this folder's contents in a GitHub repository. The `.github` folder must go with it.
2. The **Actions** tab builds it on one of GitHub's Macs. Free for public repositories.
3. The finished `Feather.ipa` appears under **Releases**.

With a Mac instead: `brew install xcodegen && xcodegen`, open `Feather.xcodeproj`, choose your team on both targets, press Run. Use Xcode 27.1 or later for iPhone Duo.

## Put it on the iPhone

1. Install [Sideloadly](https://sideloadly.io) on a Windows PC or Mac and plug in the phone.
2. Drop in `Feather.ipa`, sign in with your Apple ID, press Start.
3. On the phone, trust your Apple ID in Settings > General > VPN & Device Management. If asked, turn on Developer Mode in Settings > Privacy & Security.

A free Apple ID's signature lasts 7 days, then the app needs refreshing. A paid Apple developer account ($99 a year) lasts a year.

## Turn it on

1. Settings > Apps > Feather > Keyboards: turn on **Feather** and **Allow Full Access**.
2. Hold the globe key in any app and pick Feather.
3. GIFs: get a free key at https://partner.klipy.com, copy it, then on the keyboard tap the grid button > gear > **KLIPY key: paste it**. GIPHY keys work too.

## Good to know

- iOS doesn't let add-on keyboards put a picture into a text box. Tapping a GIF copies it; tap the text box and choose Paste.
- iOS gives add-on keyboards no microphone, and uses Apple's own keyboard in password boxes.
- What you type stays on the phone. Only GIF searches go online.

## Code

- `Core`: typing engine and layout. No Apple UI code; run `swift test`.
- `Keyboard`: the keyboard. `App`: the setup screen. `Data`: word list and emoji, made by `tools/build_data.py`.

Credits: word list from wordfreq by Robyn Speer (CC BY-SA 4.0, so a published version must keep the credit and share the list alike), word pairs from SymSpell (MIT), spelling check with dictionary-en, emoji names from emojilib and unicode-emoji-json (MIT).
