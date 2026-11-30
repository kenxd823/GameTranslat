import SwiftUI

struct GuideView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    stepCard(
                        number: "1",
                        title: "เลือกโซนข้อความของเกม (ROI)",
                        detail: "ไปที่แท็บ \"ควบคุม\" → \"โซนแปล\" แล้วเลือกตำแหน่งที่เกมแสดงบทสนทนา (เช่น กล่องบทสนทนาด้านล่าง) การเจาะจงโซนช่วยให้ OCR แม่นขึ้น เร็วขึ้น และไม่แปลตัวเลขเลือด/มินิแมพปนเข้ามา"
                    )

                    stepCard(
                        number: "2",
                        title: "เปิดหน้าต่างลอย PiP ก่อนเข้าเกม",
                        detail: "กดปุ่ม \"ขั้นที่ 1: เปิดหน้าต่างลอย PiP\" หน้าต่างซับไตเติลจะลอยขึ้นมา คุณสามารถใช้นิ้วลากย้ายมุมจอ หรือถ่าง/หุบสองนิ้วเพื่อย่อขยายขนาดได้ตามใจชอบ และจะไม่ปิดเสียงเกม"
                    )

                    stepCard(
                        number: "3",
                        title: "เริ่ม Broadcast หน้าจอ แล้วสลับไปเล่นเกม",
                        detail: "กดปุ่มวงกลม \"ขั้นที่ 2\" เลือก GameTranslate Broadcast → กด Start Broadcast รอ 3 วินาที แล้วปัดสลับไปเปิดเกมได้เลย คำแปลภาษาไทยจะอัปเดตในหน้าต่าง PiP อัตโนมัติเมื่อข้อความในเกมเปลี่ยน"
                    )

                    stepCard(
                        number: "4",
                        title: "แนะนำ Gemini API สำหรับเกมเนื้อเรื่อง",
                        detail: "เริ่มต้นแอปใช้ Google Translate ฟรีได้ทันที แต่ถ้าเล่นเกม RPG/Visual Novel แนะนำไปรับคีย์ฟรีที่ Google AI Studio แล้วนำมาใส่ในแท็บ \"ตั้งค่า\" → เลือก Gemini API จะได้สำนวนภาษาไทยที่ลื่นไหลและใช้คลังคำศัพท์เฉพาะของเกมได้"
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Label("วิธีแก้ปัญหาที่พบบ่อย", systemImage: "wrench.and.screwdriver")
                            .font(.headline)

                        bullet("หากเปิด Broadcast แล้วคำแปลไม่ขึ้น ให้เช็กในแท็บ \"ควบคุม\" ว่า App Group ขึ้นสถานะ \"พร้อม\" (หากติดตั้งผ่าน Sideloadly/AltStore ต้องเปิด App Groups ให้ตรงกันทั้งแอปหลักและ Extension)")
                        bullet("หาก Broadcast หลุดเอง ให้ลองเพิ่ม \"ความถี่การสแกน\" เป็น 1.2 - 1.5 วินาที และจำกัดโซน ROI ให้เล็กลงเพื่อลดภาระเครื่อง")
                        bullet("หากซับบังปุ่มในเกม สามารถลากหน้าต่าง PiP ไปแอบขอบจอชั่วคราวแล้วดึงกลับมาดูได้ทุกเมื่อ")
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
                .frame(width: 30, height: 30)
                .background(Color.accentColor)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(16)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
                .bold()
            Text(text)
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
    }
}
