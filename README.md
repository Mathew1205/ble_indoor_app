# BLE Indoor Positioning & MPU6050 Monitor (iOS / Flutter)

App cho **Câu 2 - Đồ án 2026** (quét 3 node BLE EFR32xG21 + cảm biến MPU6050, lọc RSSI, định vị tọa độ `(x, y)` và ánh xạ Phòng 1–4).

## Cách build file `.ipa` từ Windows (không cần máy Mac)
1. Tạo 1 repository mới trên GitHub.
2. Mở terminal trong thư mục này và push lên GitHub:
   ```powershell
   git init
   git add .
   git commit -m "Initial BLE indoor app"
   git branch -M main
   git remote add origin <URL_REPO_GITHUB_CUA_BAN>
   git push -u origin main
   ```
3. Vào tab **Actions** trên GitHub → đợi workflow **Build iOS IPA** chạy xong (~5–8 phút).
4. Tải Artifact **Runner-iOS-IPA** về máy Windows, giải nén lấy file `Runner.ipa`.
5. Mở **Sideloadly** trên Windows, cắm iPhone qua USB, kéo `Runner.ipa` vào và bấm **Start** để cài lên iPhone.

## Chế độ test nhanh không cần phần cứng
- Trên app có nút **Mô phỏng 3 Node** (icon ở góc trên bên phải) để test bản đồ `8×8`, thuật toán Trilateration / Centroid và giao diện hiển thị MPU6050 ngay trên iPhone.
