# M4 MacBook Air မှာ Display Layout patch ကို build ပြီး .dmg ထုတ်နည်း

## ၁။ ပြင်ဆင်ရမယ့်အရာတွေ

1. **Xcode** ကို App Store (သို့မဟုတ် developer.apple.com) ကနေ install လုပ်ထားပါ။
2. Terminal မှာ command line tools ကို Xcode ကို ညွှန်းပေးပါ:
   ```bash
   xcode-select -p
   # /Applications/Xcode.app/Contents/Developer လို့ ပြရမယ်။ မဟုတ်ရင်:
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   ```
3. License လက်ခံထားပါ:
   ```bash
   sudo xcodebuild -license accept
   ```
4. macOS 13+ လိုအပ်ပါတယ် — M4 Air မှာ ရှိပြီးသားပါ။

> ဒီ project က `.xcodeproj` မဟုတ်ဘဲ **SwiftPM package** ဖြစ်တာမို့ Xcode GUI ထဲက Build ခလုတ်နဲ့ .dmg မထွက်ပါဘူး။ Xcode ရဲ့ command line tools (`swift build`) နဲ့ ဆောက်ပြီး script နဲ့ ထုတ်ရပါတယ်။ Xcode ထဲမှာ `Package.swift` ကို ဖွင့်ကြည့်လို့ရပါတယ်။

## ၂။ ပြင်ထားတဲ့ source ကို သင့် Mac ပေါ်ကို ယူသွားပါ

**`sidescreen-all-changes.patch`** (အားလုံးပါတဲ့ နောက်ဆုံး patch) ကို သင့် Mac ပေါ်ကို ကူးပေးပါ — Mac display-layout, headless UX, Android auto-connect, build script, guide အားလုံး ဒီတစ်ခုထဲမှာ ပါပြီ။

```bash
git clone https://github.com/kowinhtike/KyiMal.git
cd Kyi Mal
git apply /path/to/sidescreen-all-changes.patch
git status --short   # ၁၅ ဖိုင်ခွဲ ပြောင်းထားတာ ပေါ်လာရမယ်
```

> အရင် `sidescreen-layout-fix.patch` ကို ရပြီးသားဆိုရင် ထပ်မလိုပါဘူး — `sidescreen-all-changes.patch` က အဲဒါရဲ့ အပေါ်ကနေ ဆက်ထည့်ထားတာဖြစ်လို့ **ဒီတစ်ခုတည်းကိုပဲ apply လုပ်ပါ**။ နှစ်ခုတွဲ apply လုပ်ရင် conflict ဖြစ်မယ်။

အခြားနည်း: ပြင်ဆင်ထားတဲ့ `/workspace/Kyi Mal` folder တစ်ခုလုံးကို ကူးပေးလို့လည်း ရပါတယ်။

## ၃။ Build လုပ်ပါ

**အရင် compile သီးသန့် စစ်ပါ** — ဒါမှ error ရှိရင် ရှင်းရှင်းလင်းလင်း မြင်ရမယ် (အောက် script ကလည်း ဒီအဆင့်ကိုပဲ လုပ်ပေမယ့် ထုတ်ဖို့ မကြိုးစားဘဲ အရင် ကြည့်တာ ပိုလွယ်တယ်):

```bash
cd MacHost
swift package resolve          # Sparkle dependency ကို ဆွဲချတယ် (ပထမအကြိမ်မှာပဲ)
swift build -c release
cd ..
```

✅ ဖြစ်ရင် အခုမှ DMG ထုတ်ပါ:

```bash
chmod +x scripts/build_local.sh
scripts/build_local.sh
```

M4 Air အတွက် **arm64-only** က default ဖြစ်ပါတယ် (မြန်တယ်)။ Universal လိုချင်ရင်:

```bash
scripts/build_local.sh --universal
```

ထွက်လာမယ့်အရာတွေ:
- `KyiMal.app` — build folder ထဲမှာ
- `KyiMal-1.2.1-local.dmg` — repo root မှာ

Script က လုပ်ပေးတာတွေ:
- `swift build -c release` နဲ့ binary ဆောက်တယ်
- `.app` bundle ဖွဲ့ပြီး Sparkle framework ထည့်တယ်
- **Auto-update ကို ဖယ်ထားတယ်** (`SUFeedURL` မထည့်တော့ဘူး) — ဒါက အရေးကြီးတယ်။ မဟုတ်ရင် upstream release ကို download လုပ်ပြီး သင့် patch ပါတဲ့ build ကို ပြန်ဖျက်သွားနိုင်တယ်
- Ad-hoc sign လုပ်ပြီး DMG ထုတ်ပေးတယ်

## ၄။ Install လုပ်ပါ

1. `.dmg` ကို open လုပ်ပြီး **KyiMal.app** ကို Applications ထဲကို ဆွဲထည့်ပါ (အဟောင်းကို replace ဖြစ်သွားမယ်)။
2. App ကို ဖွင့်ပါ။ လက်ရှိ Kyi Mal ငှနေရင် script က ရပ်ပေးထားပြီးသားပါ။
3. **Screen Recording permission ကို ပြန်ပေးရနိုင်ပါတယ်** — code signature ပြောင်းသွားလို့ပါ။ System Settings → Privacy & Security → Screen Recording ထဲက အဟောင်းကို ဖယ်ပြီး အသစ်ထည့်ပါ (သို့မဟုတ် prompt လာတဲ့အခါ Allow နှိပ်ပါ)။ Touch သုံးချင်ရင် Accessibility လည်း အတူတူ လုပ်ပါ။

> Bundle ID ကို `com.sidescreen.app` အတိုင်း ထားထားတာမို့ **သင့်ရဲ့ မှတ်ထားတဲ့ settings/profile တွေ မပျောက်ပါဘူး**။

## ၅။ သင့် use case အတွက် သတ်မှတ်ပါ

1. **Settings → Startup**: `Launch at Login` + `Auto-start streaming on launch` ဖွင့်ပါ၊ Startup mode ရွေးပါ။
2. **Settings → Display → Display Layout** (အသစ်ထည့်ထားတာ):
   - ✅ **Keep tablet as main display** — ပျက်နေတဲ့ built-in screen ရှိနေရင်တောင် tablet က main ဖြစ်နေမယ်
   - ✅ **Remember this layout** — size/position ကို tablet အလိုက် မှတ်ပြီး ချိတ်တိုင်း ပြန်ယူမယ်
   - **Mirror display** ကိုတော့ မဖွင့်ပါနဲ့ — extend display လိုချင်တာမို့ပါ
3. **One-Tap Headless Setup** ခလုတ်ကို နှိပ်ပါ — Launch at Login, Auto-start, tablet-as-main, remember layout အားလုံးတစ်ခါတည်း သတ်မှတ်ပေးပါမယ်။
4. Tablet ကို ချိတ်ပြီး စမ်းပါ။ နောက်တစ်ခါ login ဝင်တာနဲ့ပဲ အဆင်သင့် ဖြစ်နေမယ်။

> **Tablet ကို လုံးဝ မထိချင်ရင်:** Android မှာ အသစ်ထည့်ထားတဲ့ **Auto-connect on launch** ကို ဖွင့်ပေးရပါမယ် — ဒါက Play Store APK မှာ မပါဘူး၊ custom APK လိုတယ်။ Mac-only အပြောင်းအလဲတွေကတော့ Play Store APK နဲ့ပဲ အဆင်ပြေပါတယ်။

## ၆။ ဖြစ်တတ်တဲ့ ပြဿနာတွေ

| ပြဿနာ | ဖြေရှင်းနည်း |
|---|---|
| `xcode-select: error` | `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` |
| `unable to find utility 'swift'` | `sudo xcodebuild -license accept` ပြီး Terminal ကို ပြန်ဖွင့်ပါ |
| "Kyi Mal is damaged" | `sudo xattr -dr com.apple.quarantine /Applications/KyiMal.app` |
| Sparkle framework မတွေ့ဘူး | `cd MacHost && swift package resolve` ပြီးမှ script ပြန်လုပ်ပါ |
| Permission ပြန်မတောင်းတာ | Screen Recording ထဲက Kyi Mal entry ကို ဖယ်ပြီး app ကို ပြန်ဖွင့်ပါ |

## ၇။ မှတ်ထားရမယ့်အချက်

- **Auto-update ပိတ်ထားတာက ရည်ရွယ်ချက်ရှိပါတယ်**။ နောက်ထပ် patch အသစ်ထွက်ရင် patch ကို ပြန် apply ပြီး `scripts/build_local.sh` ပြန်လုပ်ရမယ်။
- Ad-hoc signed build က သင့်ကိုယ်ပိုင် Mac အတွက် အဆင်ပြေပါတယ်။ တခြားသူတွေကို ဖြန့်ချိချင်ရင် Apple Developer ID + notarization လိုတယ် — repo ထဲက `scripts/sign_app.sh` နဲ့ `scripts/notarize.sh` က အဆင်သင့်ရှိပါတယ်။
- Play Store က Android APK ကိုပဲ ဆက်သုံးလို့ရပါတယ် — protocol မပြောင်းထားဘူး။
