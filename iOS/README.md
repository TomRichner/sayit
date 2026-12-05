# Say It for iPhone

Highlight a passage in the reader and tap **Say It** in the selection menu. **Speak** reads the whole document. **Stop** interrupts playback or preparation. The citation toggle skips bracketed Pandoc citations when speaking and preserves the text in the editor.

## Read a selection from another app

After installing the app, open the signed **Say It.shortcut** on the phone and tap **Add Shortcut**. The first time you use it, Shortcuts may ask for permission to pass the text to Say It. Alternatively, set it up in Apple Shortcuts:

1. Create a shortcut named **Say It**. Open its details and enable **Show in Share Sheet**.
2. Tap the input types in the **Receive** row and select **Text**. You can also select **Rich Text** for apps that share formatted selections.
3. Add **Speak Selected Text** from the **Say It** app. Tap its **Text** parameter and select **Shortcut Input**.
4. In an app such as Notes, highlight a passage, tap **Share**, then **Say It**. Say It reads the selected passage in the background using the voice and speed saved in the reader. If needed, use the arrow in the selection menu to find **Share**.

For copied text, run the shortcut from the Action Button or by asking Siri. When creating the shortcut manually, set **If There’s No Input** to **Get Clipboard**.

The host app must share the selected text. Sharing a page URL supplies the URL itself. Inside Say It, the selection menu action works immediately after installation.

## Voices

Choose **Phonon 31M English** for the smaller English model, **Qwen3 TTS 0.6B** for multilingual speech, or **Apple system voice**. First use of a neural voice downloads its pinned model files from Hugging Face (about 110 MB for Phonon and a 2 GB storage estimate for Qwen). Subsequent reads use the cached model while it remains on the device. Text and inference stay on the iPhone. Select **Speed** below the voice picker to choose 0.5× through 2× for the next reading. The reader uses the GPU for neural speech. Shared text uses the CPU so the source app can stay in front.

## Run on iPhone

Open `SayIt-iOS.xcodeproj` in Xcode. Choose your development team under **SayIt-iOS → Signing & Capabilities**, select the connected iPhone, and run the **SayIt-iOS** scheme. The deployment target is iOS 17. Use Xcode with Swift 6.2 or later.

## Build and test

From the repository root, regenerate the project after editing the spec, then build or test.

```sh
xcodegen generate --spec iOS/project.yml
xcodebuild -project iOS/SayIt-iOS.xcodeproj -scheme SayIt-iOS \
    -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project iOS/SayIt-iOS.xcodeproj -scheme SayIt-iOS \
    -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' test
```

The optional **ModelSmoke** scheme downloads the chosen model and checks for finite, non-silent 24 kHz audio. Pass `SAYIT_PHONE_SMOKE_VOICE='Phonon 31M English'` or `SAYIT_PHONE_SMOKE_VOICE='Qwen3 TTS 0.6B'` to xcodebuild. Run ModelSmoke on a physical iPhone. Simulator uses Apple system speech because its Metal driver lacks the shared heaps required by MLX.

To produce an importable copy of the included share shortcut on a Mac, run:

```sh
mkdir -p Build/iOS
cp 'iOS/Shortcuts/Say It.plist' 'Build/iOS/Say It unsigned.shortcut'
shortcuts sign --mode anyone --input 'Build/iOS/Say It unsigned.shortcut' --output 'Build/iOS/Say It.shortcut'
```

The shortcut references the default bundle ID `sh.sayit.iphone.local`. If you change it, recreate the shortcut using the steps above.
