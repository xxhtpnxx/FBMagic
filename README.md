# FBMagic

Tweak cho iOS (jailbreak) tự tích sẵn nhóm trong màn **"Thêm nhóm"** của app Facebook và bấm **Lưu**.

- Mặc định: tích **8 nhóm đầu tiên** (`kPickFirstN = 8`).
- Đặt `kPickFirstN = 0` để tích theo danh sách tên trong `GroupList()`.
- `kAutoSave = NO` nếu muốn tự bấm Lưu.

## Build
```sh
make package install
```
Chỉ build bản **rootless** (Dopamine, palera1n rootless).

Chưa thử trên máy thật. Xem log bằng Console, lọc `[FBMagic]`.

## Tải bản build sẵn
Mỗi lần push lên `main`, GitHub Actions tự build và đăng file `.deb` (rootless, `iphoneos-arm64`) ở mục **Releases**.
