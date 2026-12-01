import SwiftUI

struct GuideView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Section 1: Back Tap Full-Screen In-Place (Recommended for Card/Menu games & Free Apple ID!)
                    VStack(alignment: .leading, spacing: 12) {
                        Label("โหมด 1: เคาะหลังเครื่องแปลทับทั้งจอ (แนะนำที่สุด!)", systemImage: "hand.tap.fill")
                            .font(.headline)
                            .foregroundColor(.accentColor)

                        Text("เหมาะมากสำหรับเกมการ์ด/เมนูเยอะๆ (เช่น Digimon) เพราะจะวาดภาษาไทยทับตรงตำแหน่งปุ่มและการ์ดเดิมเต็มหน้าจอ โดยไม่ต้องสลับออกจากเกม และใช้งานได้ 100% บน Apple ID ฟรี")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        stepCard(
                            number: "1",
                            title: "สร้างคำสั่งลัดในแอป \"คำสั่งลัด (Shortcuts)\" ของ iPhone",
                            detail: "เปิดแอป คำสั่งลัด (Shortcuts) → กดปุ่ม + มุมขวาบน → เพิ่ม 3 คำสั่งเรียงกัน:\n1) \"ถ่ายภาพหน้าจอ\" (Take Screenshot)\n2) ค้นหา GameTranslate → เลือก \"แปลหน้าจอเกมเป็นภาพไทย (EN → TH)\" (เชื่อมอินพุตเป็น ภาพหน้าจอ)\n3) \"ดูแบบรวดเร็ว\" (Quick Look)\nจากนั้นตั้งชื่อคำสั่งลัด เช่น \"แปลเกม\""
                        )

                        stepCard(
                            number: "2",
                            title: "ผูกกับ \"แตะด้านหลังเครื่อง 2 ครั้ง\" (Back Tap)",
                            detail: "ไปที่ การตั้งค่า iPhone → การช่วยการเข้าถึง → สัมผัส → แตะด้านหลัง → แตะสองครั้ง → เลื่อนลงล่างสุดแล้วเลือกคำสั่งลัด \"แปลเกม\" ที่สร้างไว้"
                        )

                        stepCard(
                            number: "3",
                            title: "ใช้งานจริงในเกม!",
                            detail: "เวลาเล่นเกมแล้วอยากอ่านทั้งหน้าจอหรือเอฟเฟกต์การ์ด แค่เคาะหลังเครื่อง iPhone 2 ครั้ง → รอ ~1-2 วินาที ภาพทั้งหน้าจอที่เป็นภาษาไทยจะเด้งขึ้นมาให้ซูมอ่านทันที → กด \"เสร็จสิ้น\" เพื่อเล่นเกมต่อได้เลย!"
                        )
                    }

                    Divider()

                    // Section 2: Real-time PiP Broadcast
                    VStack(alignment: .leading, spacing: 12) {
                        Label("โหมด 2: หน้าต่างลอย PiP แบบเรียลไทม์", systemImage: "pip.enter")
                            .font(.headline)

                        stepCard(
                            number: "1",
                            title: "เลือกรูปแบบ PiP และโซนข้อความ (ROI)",
                            detail: "ในแท็บ \"ควบคุม\" เลือกได้ 2 แบบ:\n• \"ซับไตเติล\" — เหมาะอ่านบทสนทนา/เอฟเฟกต์การ์ด\n• \"ทับภาพทั้งจอ\" — แปลทับตำแหน่งเดิมทั้งหน้าจอในหน้าต่าง PiP (แนะนำตั้งโซนเป็น ทั้งหน้าจอ)"
                        )

                        stepCard(
                            number: "2",
                            title: "เปิดหน้าต่างลอย PiP แล้วเริ่ม Broadcast",
                            detail: "กด \"ขั้นที่ 1: เปิดหน้าต่างลอย PiP\" ก่อนเสมอ จากนั้นกดปุ่มสีเขียว \"ขั้นที่ 2\" (หรือปัด Control Center → กดค้างปุ่มอัดหน้าจอ ◉ → เลือก GameTranslate Broadcast) แล้วสลับเข้าเกมได้เลย"
                        )
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Label("เคล็ดลับให้แปลเกมสละสลวยและแม่นขึ้น", systemImage: "sparkles")
                            .font(.headline)

                        bullet("เริ่มต้นแอปใช้ Google ฟรีได้ทันที แต่แนะนำไปขอคีย์ฟรีที่ Google AI Studio แล้วใส่ในแท็บ \"ตั้งค่า\" → เลือก Gemini API จะแปลเอฟเฟกต์การ์ดและคำศัพท์เกมเป็นธรรมชาติกว่ามาก")
                        bullet("สามารถเพิ่มคลังคำศัพท์เกม (Glossary) ในแท็บตั้งค่า เช่น Digivolve → พัฒนาร่าง, Tamer → เทมเมอร์ เพื่อให้แปลตรงกันทั้งเกม")
                        bullet("ลองทดสอบแปลภาพทั้งจอได้ทันทีในแท็บ \"ทดสอบ\" → เลือกรูปแคปหน้าจอเกมจากคลังภาพ")
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground))
                    .cornerRadius(16)
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("วิธีใช้งาน")
        }
    }

    private func stepCard(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.headline)
                .foregroundColor(.white)
                .frame(width: 28, height: 28)
                .background(Color.accentColor)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.bold())
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(14)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
                .bold()
            Text(text)
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}
