# RUM V11 Unified (Modular GitHub Structure)

Dự án đã được tách từ 1 file lớn (~24.800 dòng) thành 13 module trong thư mục `src/` để dễ đọc, dễ sửa và quản lý trên GitHub, đồng thời giữ nguyên 100% logic gốc khi build ra `dist/RUM_V11.lua`.

## Cấu trúc thư mục

```text
.
├── src/
│   ├── 00_bootstrap.lua            # Kiểm tra LocalPlayer, dọn bản cũ
│   ├── 01_rum_core.lua             # RUM Core (Util, Storage, Config, State, Bus, Metrics, Tests, Spill, V11)
│   ├── 02_ui_base.lua              # Bảng màu, helper tạo UI, khung Main/Header/Tabs, hệ thống Log
│   ├── 03_security_gate.lua        # Gate mã bảo mật (039940), kéo di chuyển, thu nhỏ
│   ├── 04_scanner_engine.lua       # Thu thập Instance, Observe, Event Recorder, Analysis, QA/Unified
│   ├── 05_v7_layers.lua            # V7 (Hook Remote, Raw Logger, Source Decompile, 7 Lớp, Static/Dynamic)
│   ├── 06_v8_mechanisms.lua        # V8M (Phân tích cơ chế & thể loại) + Tab 7 Lớp
│   ├── 07_master_db.lua            # MDB (Master Database gộp nhiều lần quét)
│   ├── 08_v9_systems.lua           # V9 (12 hệ thống chuyên sâu + Spec + AI Report)
│   ├── 09_v10_deep_analysis.lua    # V10 Deep Analysis
│   ├── 10_v10_intel.lua            # V10 Intel (Semantic Map, Action Lifecycle, Verifier...)
│   ├── 11_v10_unify_and_ai_hub.lua # RUM Unify + AI Hub
│   └── 12_ui_tabs_and_export.lua   # Giao diện các tab (V9, V10, Export, System, Runtime Obs, Deep)
├── dist/
│   └── RUM_V11.lua                 # File gộp hoàn chỉnh để chạy trên Roblox
├── .github/workflows/build.yml     # Tự động build lại dist/RUM_V11.lua khi sửa src/ trên GitHub
├── build.py                        # Script gộp src/*.lua -> dist/RUM_V11.lua
└── README.md
```

## Cách chạy trên Roblox

Sau khi upload repo lên GitHub (chế độ Public), chạy bằng link raw của `dist/RUM_V11.lua`:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/<USER>/<REPO>/main/dist/RUM_V11.lua"))()
```

## Cách sửa code và build lại

- **Cách 1 (trên máy):** Sửa file trong `src/`, sau đó chạy:
  ```bash
  python3 build.py
  ```
- **Cách 2 (trực tiếp trên web GitHub):** Sửa file trong `src/` rồi Commit vào nhánh `main` — GitHub Actions (`.github/workflows/build.yml`) sẽ tự động chạy `build.py` và cập nhật `dist/RUM_V11.lua`.

## Đổi mã bảo mật

Mở `src/03_security_gate.lua` và sửa dòng:
```lua
local ACCESS_CODE = "039940"
```
