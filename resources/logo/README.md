# Logo & Icon Guide

Hướng dẫn tạo logo cho Kyi Mal.

---

## Files cần tạo

| File | Kích thước | Format | Dùng ở đâu |
|------|------------|--------|------------|
| `kyimal-icon.png` | 1024x1024 | PNG | Master icon source — macOS, Android, website, README |
| `main_logo.png` | 512x512 | PNG | Website / docs logo |

---

## Concept Ideas

### Option 1: Two Screens
```
┌─────┐ ┌─────┐
│     │ │     │
│  M  │ │  T  │
│     │ │     │
└─────┘ └─────┘
   ↔️
```
Hai màn hình (Mac + Tablet) với connection indicator

### Option 2: Extended Display
```
┌──────────────┐
│    ┌────┐    │
│    │    │    │
│    └────┘    │
└──────────────┘
```
Một màn hình lớn với phần mở rộng

### Option 3: Abstract S
```
   ╭──╮
  ╱    ╲
 ╱      ╲
╱────────╲
         ╱
        ╱
╲──────╱
```
Chữ S cách điệu với gradient

---

## Style Guide

**Colors:**
- Primary: #007AFF (Apple Blue)
- Secondary: #5856D6 (Purple)
- Gradient: Blue → Purple
- Background: Transparent hoặc White

**Shape:**
- Rounded square (iOS style): corner radius ~22%
- Hoặc Circle

**Design Principles:**
- Simple, recognizable at small sizes
- Works on both light & dark backgrounds
- Không quá chi tiết (icon nhỏ sẽ bị mờ)

---

## Tools để tạo

### Free:
- [Figma](https://figma.com) - Vector design
- [Canva](https://canva.com) - Easy templates
- [SF Symbols](https://developer.apple.com/sf-symbols/) - Apple icons

### Paid tools:
- Sketch
- Adobe Illustrator
- Affinity Designer

---

## Quick Start với SF Symbols

Nếu muốn nhanh, dùng SF Symbols:

```swift
// macOS: Export icon từ SF Symbols app
// Symbol: "rectangle.on.rectangle" hoặc "display.2"
```

1. Mở SF Symbols app
2. Tìm "display" hoặc "rectangle"
3. Export với màu #007AFF
4. Thêm vào rounded square background

---

## Sau khi tạo xong

1. Đặt files vào thư mục này
2. Copy `kyimal-icon.png` sang:
   - `website/assets/main_logo.webp` (256x256) và `website/assets/favicon.png` (64x64)
   - `MacHost/Resources/AppIcon.iconset` → `AppIcon.icns`
   - `AndroidClient/app/src/main/res/mipmap-*/` (48/72/96/144/192, cả `ic_launcher.png` và `ic_launcher_round.png`)

3. Update paths trong README.md và website/index.html
