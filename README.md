# TNDP x FCXPVN x Multiplysound (macOS & Windows 10/11)

Bộ phần mềm Studio **miễn phí 100% & mã nguồn mở (MIT)** hỗ trợ song song **macOS (Apple Silicon & Intel)** và **Windows 10/11 (64-bit)** với giao diện Obsidian-Gold đồng nhất 1:1 — được thiết kế chuyên biệt để khai thác trọn vẹn **Kho hơn 4.000+ file SFX & Nhạc Điện Ảnh thu âm thật đủ 12 Tone của Multiply Sound**, kết hợp tự dò tông (Key + BPM), xếp lớp đa kênh (Stack), **AI Soạn nhạc phim** và **AI Tự nhận diện Video ghép SFX đúng Tone ngay bên dưới Video**.

![Kho hơn 4.000+ SFX đủ 12 Tone của Multiply Sound](screenshots/multiply_4000_sfx_vault.png)

![Tổng quan TNDP x FCXPVN x Multiplysound](screenshots/overview.png)

---

## 📥 Tải về

> Bản tối ưu của [ntvmedia35/tndp-x-fcxpvn-x-multiplysound](https://github.com/ntvmedia35/tndp-x-fcxpvn-x-multiplysound) (MIT): cập nhật OTA an toàn hơn (bắt buộc SHA-256, chỉ tải từ GitHub Releases của repo này), khoá các lệnh IPC và bật sandbox, mã hoá API key trên Windows, quét thư viện không làm đơ cửa sổ.

### 1. Kho SFX 12 Tone của Multiply Sound
Kho âm thanh **không** đi kèm repo và không thuộc giấy phép MIT. Hãy mua bản quyền chính thức tại https://multiplysound.com/ rồi mở app bấm **Chọn file nén & giải nén…**.

### 2. Windows 10 / 11 (64-bit)
Tải `Setup .exe` hoặc `Portable .exe` tại trang phát hành: https://github.com/rommabu/tndp-multiplysound-optimized/releases/latest

### 3. macOS (macOS 14+)
Hiện chưa có bản dựng sẵn cho macOS trong repo này. Hãy tự biên dịch theo hướng dẫn bên dưới.

---

## 🔥 Điểm Mấu Chốt Nhất: Giải Phóng Sức Mạnh Kho Hơn 4.000+ SFX Các Tone Của Multiply Sound

Bình thường khi sử dụng kho **Multiply Sound** (> 4.000+ file WAV), mỗi hiệu ứng (*Melodic Riser, Melodic Hit, Tonal Transition, Story Loop, Pad/Drone, Cello, Felt Piano, Bass Moog, Sonar Hit…*) đều được hãng thu âm thật thành **12 file WAV riêng cho 12 tone nhạc lý** nằm rải rác trong hàng trăm thư mục con. Nếu duyệt thủ công bằng Finder hay Windows Explorer sẽ cực kỳ rối, tốn thời gian và rất dễ nhặt nhầm file dẫn tới **lệch tone (chỏi key)** với nhạc nền của video.

**`TNDP x FCXPVN x Multiplysound` giải quyết triệt để bài toán đó (giống hệt nhau 1:1 trên cả Mac & Windows):**

1. **🎹 Gom 4.000+ File Lẻ Thành Bàn Điều Khiển 12 Tone Thông Minh**
   - Chọn 1 Tông dự án trên thanh 12 nốt (`C → B`, `Major / Minor`), hoặc thả bài nhạc nền đang dựng vào thanh đáy để thuật toán **Temperley Chroma FFT** tự dò `Key + BPM`: **toàn bộ hơn 4.000+ file SFX lập tức đồng bộ sang đúng file thu âm thật của tone đó** (kèm chế độ *Khớp tương đối* ví dụ `A Minor ↔ C Major`).
   - Bàn phím **Đàn Piano 12 nốt** ở cột bên phải cho phép nghe thử từng tone và **kéo thả 1 chạm** đúng file WAV chuẩn tone vào thẳng timeline **Final Cut Pro, Premiere Pro, DaVinci Resolve, CapCut PC**.

2. **🎬 Video AI SFX — Tự Rút SFX Đúng Tone Từ Kho 4.000+ Đặt Thẳng Dưới Video**
   - Kéo thả video (`.mp4`, `.mov`, `.mkv`, `.m4v`) vào mục **Video AI SFX** → app tự quét điểm cắt cảnh (`Hard Cut`), chuyển động mạnh (`Motion Peak`), chớp sáng (`Flash`) và khung hình **Tiêu đề / Logo**.
   - AI (**ChatGPT Vision**, **DeepSeek 4.1 Flash**, **Google Gemini Vision** hoặc **Offline Video AI**) tự rút đúng *Melodic Riser, Tonal Transition/Whoosh, Melodic Hit/Boom, Story Loop & Drone* **cùng tone** từ kho 4.000+ SFX của Multiply Sound (hoặc kết hợp thêm kho SFX cá nhân của bạn) đặt chuẩn từng khung hình vào **Stack nằm ngay bên dưới Video**.
   - Xuất thẳng ra **Video MP4 kèm SFX**, **Timeline FCPXML 1.9** hoặc **WAV 24-bit / 48 kHz (kèm Peak Limiter)**.

3. **🎼 AI Soạn Nhạc Phim Đa Thư Viện (Multi-Library Film Score Composer)**
   - Mô tả cảnh phim bằng tiếng Việt → AI tự chọn Tông + BPM và phối từ 6–14 lớp âm thanh từ kho 4.000+ SFX 12 tone của Multiply Sound trộn mượt với mọi thư mục nhạc/SFX riêng trong *Kho của tôi*.

4. **🔄 Tự Cập Nhật 1 Chạm Ngay Trong App (OTA Auto-Update + Hot Remote Config)**
   - Tự tải, xác thực `SHA-256` và nâng cấp ngay trong ứng dụng trên cả macOS (`.app`) lẫn Windows (`.exe`), giữ nguyên 100% dữ liệu & API Key.

---

## 🛠 Tự Biên Dịch Từ Mã Nguồn Mở (MIT License)

### Trên macOS (macOS 14+ · Xcode / Swift 5.9+)
```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh
# Kết quả: dist/TNDP x FCXPVN x Multiplysound.app
```

### Trên Windows 10/11 (Node.js 20+)
```bash
cd windows-app
npm install
npm run selftest
npm run dist:win
# Kết quả trong windows-app/release/:
# - TNDP-x-FCXPVN-x-Multiplysound-Windows-Setup-1.2.0.exe
# - TNDP-x-FCXPVN-x-Multiplysound-Windows-Portable-1.2.0.exe
```
