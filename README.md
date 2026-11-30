# GameTranslate (iOS Real-time PiP Game Translator: EN → TH)

แอปแปลภาษาหน้าจอเกมแบบเรียลไทม์สำหรับ **iOS (iPhone / iPad)** รองรับภาษา **อังกฤษ → ไทย** โดยแสดงคำแปลเป็นหน้าต่างลอย **Picture-in-Picture (PiP)** เหนือตัวเกม และออกแบบให้สามารถพัฒนาบน Windows แล้ว **Build ไฟล์ `.ipa` ผ่าน GitHub Actions โดยไม่ต้องใช้เครื่อง Mac**

---

## สถาปัตยกรรมระบบ

```text
[หน้าจอเกม iOS]
      │ ReplayKit Broadcast (30-60 FPS)
      ▼
[BroadcastExtension]  ← กิน RAM ต่ำมาก (< 15 MB, ไม่โดน iOS Jetsam 50 MB ปิด)
  • Throttle ตาม scanInterval (ค่าเริ่มต้น 1.0 วินาที)
  • ตรวจจับความเปลี่ยนแปลงด้วย 16×16 Luma Diff (ไม่กินหน่วยความจำ)
  • รองรับทั้งเกมแนวตั้งและแนวนอน (RPVideoSampleOrientationKey)
  • ตัดเฉพาะโซนข้อความ (ROI) + ย่อภาพ ≤ 960px + บีบอัด JPEG (~50-100 KB)
  • บันทึกลง App Group + ส่ง Darwin Notification
      │
      ▼
[Main App: GameTranslate]  ← ทำงานต่อเนื่องเบื้องหลังด้วย PiP + Silent Audio (.mixWithOthers)
  • Apple Vision OCR (VNRecognizeTextRequest en-US) แยกบรรทัดตามลำดับการอ่าน
  • กรองตัวเลข HUD สั้นๆ และข้ามข้อความซ้ำ (Levenshtein Similarity + LRU Cache)
  • แปล อังกฤษ → ไทย:
      1. Google Translate (ฟรี ไม่ต้องใช้ API Key — เริ่มใช้ได้ทันที)
      2. Gemini API (แนะนำสำหรับเกม RPG/เนื้อเรื่อง รองรับ Glossary คำศัพท์เฉพาะ)
      3. OpenAI-Compatible API (GPT / DeepSeek / Groq / Ollama)
  • เรนเดอร์ซับภาษาไทยเป็น CMSampleBuffer → แสดงในหน้าต่างลอย PiP (ไม่ปิดเสียงเกม)
```

---

## วิธี Build ไฟล์ `.ipa` โดยไม่มีเครื่อง Mac (ผ่าน GitHub Actions)

โปรเจกต์นี้ตั้งค่า **XcodeGen** (`project.yml`) และ **GitHub Actions** (`.github/workflows/build-ios.yml`) ไว้พร้อมแล้ว:

1. สร้าง Repository บน GitHub (Public หรือ Private ก็ได้)
2. Push โค้ดจากโฟลเดอร์นี้ขึ้น branch `main`:
   ```powershell
   git add .
   git commit -m "Initial GameTranslate iOS PiP translator"
   git branch -M main
   git remote add origin https://github.com/<your-username>/<your-repo>.git
   git push -u origin main
   ```
3. เข้าไปที่แท็บ **Actions** บน GitHub → เลือก workflow **Build iOS IPA (Unsigned)**
4. รอประมาณ 2–3 นาที (รันบน `macos-15` ฟรีของ GitHub) เมื่อเสร็จให้ดาวน์โหลดไฟล์ **`GameTranslate-unsigned-ipa`** (แตก zip จะได้ `GameTranslate-unsigned.ipa`)

---

## วิธีติดตั้ง `.ipa` ลง iPhone จากเครื่อง Windows

เลือกวิธีที่สะดวกที่สุด:

### วิธีที่ 1: **AltStore / SideStore** *(แนะนำที่สุดสำหรับแอปที่มี App Group + Broadcast Extension)*
1. ติดตั้ง AltServer บน Windows (หรือใช้ SideStore) และติดตั้งลง iPhone
2. โอนไฟล์ `GameTranslate-unsigned.ipa` เข้า iPhone → เปิดด้วย AltStore / SideStore
3. AltStore/SideStore จะจัดการ Re-sign ทั้งแอปหลัก + `BroadcastExtension` และผูก **App Group** ให้ตรงกันอัตโนมัติ (ใช้ทั้งหมด 2 App ID จากโควต้า 3 App ID ของ Apple ID ฟรี)

### วิธีที่ 2: **Sideloadly** (บน Windows)
1. ดาวน์โหลดและเปิด **Sideloadly** บน Windows แล้วเสียบสาย iPhone
2. ลากไฟล์ `GameTranslate-unsigned.ipa` วางลงไป ใส่ Apple ID ของคุณ
3. กด **Advanced Options** → ตรวจสอบว่าไม่ได้ติ๊กปิด Extension/App Groups แล้วกด **Start**
4. บน iPhone ไปที่ **การตั้งค่า → ทั่วไป → VPN และการจัดการอุปกรณ์** แล้วกดเชื่อถือ (Trust) Apple ID ของคุณ

---

## วิธีใช้งานขณะเล่นเกม

1. เปิดแอป **GameTranslate** → แท็บ **ตั้งค่า** เลือกโซนข้อความ (ROI) ให้ตรงกับกล่องบทสนทนาของเกม (เช่น *กล่องบทสนทนาด้านล่าง*)
2. (แนะนำ) ถ้าเล่นเกมเนื้อเรื่อง ให้ใส่ **Gemini API Key** (ขอฟรีได้ที่ Google AI Studio) และเลือกผู้ให้บริการเป็น **Gemini API**
3. ที่แท็บ **ควบคุม**:
   - กด **ขั้นที่ 1: เปิดหน้าต่างลอย PiP**
   - กดปุ่มวงกลม **ขั้นที่ 2** → เลือก `GameTranslate Broadcast` → กด **Start Broadcast**
4. สลับไปเปิดเกมที่ต้องการเล่นได้เลย หน้าต่าง PiP จะลอยแสดงคำแปลภาษาไทยแบบเรียลไทม์ (ลากย้ายหรือถ่างนิ้วขยายขนาดได้)

---

## โครงสร้างไฟล์หลัก

- `project.yml` — สเปกโปรเจกต์สำหรับ XcodeGen (Target แอปหลัก + Broadcast Extension)
- `.github/workflows/build-ios.yml` — Workflow Build `.ipa` บน macOS อัตโนมัติ
- `Shared/` — ค่าคงที่, การตั้งค่าที่แชร์ผ่าน App Group, และตัวส่งสัญญาณ Darwin Notification
- `BroadcastExtension/SampleHandler.swift` — ระบบจับภาพหน้าจอเกมแบบประหยัด RAM
- `GameTranslate/Services/` — `OCRService`, `TranslationService`, `TextSimilarity`, `PiPSubtitleRenderer`, `PiPManager`, `TranslationCoordinator`
- `GameTranslate/Views/` — หน้าจอ `LiveControlView`, `ROISelectorView`, `TestSandboxView`, `SettingsView`, `GuideView`
