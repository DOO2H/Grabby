# Grabby

A Safari media sniffer and downloader tweak for jailbroken iOS 15–16 (Dopamine rootless and roothide). It detects videos, audio and subtitles on web pages, lets you pick quality and format, and downloads them with multiple connections into the Files app or Photos.

Package: `com.grabby.tweak` · Version: 1.0.0

## Features

- **Media detection:** injected JavaScript in the main page and iframes observes `fetch`, `XMLHttpRequest`, `<video>`, `<audio>` and `<track>` elements, and native `NSURLSession` requests are monitored so request headers such as `Referer` and `User-Agent` can be reused.
- **Formats:** MP4, HLS (`.m3u8`), DASH (`.mpd`), WEBM, MKV, MOV, audio files, and `.vtt` / `.srt` subtitles (VTT is converted to SRT).
- **Quality selection:** reads HLS master playlists and shows resolution, duration and approximate size before downloading.
- **Download options:** rename the file, copy the direct link, copy an `FFmpeg` or `cURL` command with headers, or open the stream in an external player.
- **Fast, resilient downloads:** multi-connection downloads for HLS segments and MP4 ranges, automatic retries, pause/resume/cancel, and background execution time.
- **Remux and save:** merges segments and remuxes to `.ts` or `.mp4` without re-encoding through `ffmpeg` when installed, and saves to Files (`Grabby` folder) and/or Photos.
- **DRM awareness:** detects DRM-protected streams (FairPlay / Widevine) and shows a clear message instead of failing silently. Grabby does not decrypt DRM content.
- **Settings pane:** a PreferenceLoader bundle (`GrabbyPrefs`) in the Settings app.
- **Rootless and roothide paths:** `GRRootPath` resolves jailbreak paths so the same code works on both layouts.

## Requirements

- Jailbroken iOS 15–16 with ElleKit/Substrate and PreferenceLoader.
- Recommended: the `ffmpeg` package from Sileo for remuxing to MP4, DASH downloads and embedded subtitles.

## Build

```bash
export THEOS=~/theos
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide
```

The GitHub Actions workflow builds both variants. Prebuilt packages are on the [Releases](https://github.com/DOO2H/Grabby/releases) page:
- `Grabby_1.0.0_roothide.deb`
- `Grabby_1.0.0_rootless.deb`

## Install

1. Download the `.deb` for your jailbreak.
2. Open it in **Sileo** and install.
3. Respring.

## Use

1. Open a page with a video in **Safari**.
2. Tap the floating **Grabby** button to open the sheet with detected media and downloads.
3. Choose quality, subtitles, format and save location, then start the download.
4. Adjust options in **Settings → Grabby**.

Please only download media you have the right to save.

---

<div dir="rtl">

# Grabby (بالعربية)

تويك لالتقاط وتحميل الوسائط من Safari على أجهزة iOS 15–16 المجلبرة (Dopamine rootless وroothide). يكتشف الفيديو والصوت والترجمة في صفحات الويب، ويتيح اختيار الجودة والصيغة، ويحمّلها بعدة اتصالات إلى تطبيق الملفات أو الصور.

## المميزات

- **اكتشاف الوسائط:** JavaScript محقون في الصفحة والإطارات يراقب `fetch` و`XMLHttpRequest` وعناصر الفيديو والصوت والترجمة، مع مراقبة طلبات `NSURLSession` لإعادة استخدام الترويسات.
- **الصيغ:** MP4 وHLS وDASH وWEBM وMKV وMOV وملفات الصوت والترجمة VTT/SRT (مع تحويل VTT إلى SRT).
- **اختيار الجودة:** قراءة قوائم HLS الرئيسية وعرض الدقة والمدة والحجم التقريبي.
- **خيارات التحميل:** تعديل الاسم، نسخ الرابط، نسخ أمر FFmpeg أو cURL مع الترويسات، أو الفتح في مشغل خارجي.
- **تحميل سريع وثابت:** اتصالات متعددة، إعادة محاولة تلقائية، إيقاف مؤقت واستئناف وإلغاء، وعمل في الخلفية.
- **الدمج والحفظ:** دمج المقاطع والتحويل إلى TS أو MP4 بدون إعادة ترميز عبر `ffmpeg` عند تثبيته، والحفظ في الملفات و/أو الصور.
- **التعامل مع DRM:** يكتشف المحتوى المحمي ويعرض تنبيهاً واضحاً، ولا يقوم بفك تشفير DRM.
- **صفحة إعدادات** في تطبيق الإعدادات.
- **دعم rootless وroothide** عبر تحديد مسارات الجلبريك.

## المتطلبات

- جهاز مجلبر مع ElleKit/Substrate وPreferenceLoader.
- يُنصح بتثبيت `ffmpeg` من Sileo.

## البناء والتثبيت

ابنِ الحزمة بأوامر القسم الإنجليزي، أو حمّل الحزمة الجاهزة من [Releases](https://github.com/DOO2H/Grabby/releases)، ثم افتحها في Sileo وثبّتها وأعد الـ Respring.

## الاستخدام

1. افتح صفحة فيها فيديو في **Safari**.
2. اضغط زر **Grabby** العائم.
3. اختر الجودة والترجمة والصيغة ومكان الحفظ وابدأ التحميل.

يرجى تحميل الوسائط التي تملك حق حفظها فقط.

</div>
