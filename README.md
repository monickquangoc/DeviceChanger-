# DeviceChanger Pro 5.0 — PER-APP, SAFE ONLY (palera1n rootless, iOS 15.8)

Bản 5.0 cắt bỏ **toàn bộ** anti-jailbreak và mọi hook file hệ thống.
Không còn `stat`, `fopen`, `access`, `opendir`, `sysctl`, `csops`, `dlopen`, `getenv`,
`_dyld_get_image_name`, không observer toàn cục, không `exit()` trong tweak.
=> Không còn đường nào tạo vòng lặp đệ quy.

## Luồng load (an toàn)

```
dylib load mọi process (DCPTweak.plist rỗng)
        │
        ▼
%ctor:
   currentBundleID = [[NSBundle mainBundle] bundleIdentifier]
   - nil / rỗng                        -> return
   - bắt đầu "com.apple."              -> return  (Settings, SpringBoard, Sileo? không)
   - không có trong EnabledApps        -> return  (Sileo, TikTok, mọi app chưa bật)
   - có trong EnabledApps              -> DCPInstallHooks()
```

App không nằm trong `EnabledApps` **không bị swizzle một method nào** — chỉ tốn
một lần đọc CFPreferences rồi thoát.

## Hook (chỉ trong app được chọn)

| Class / Symbol | Method | Nguồn fake |
|---|---|---|
| UIDevice | name | `name` |
| UIDevice | model | `model` |
| UIDevice | systemVersion | `version` |
| UIDevice | identifierForVendor | `idfv` (UUID) |
| UIDevice | batteryLevel | `battery` |
| UIDevice | batteryState | `batteryState` |
| ASIdentifierManager | advertisingIdentifier | `idfa` (UUID) |
| CLLocationManager | location | `lat` / `lon` |
| CTCarrier | carrierName | `carrier` |
| MGCopyAnswer | `ProductType`, `ProductVersion`, `SerialNumber` | `model`, `version`, `serial` |
| IORegistryEntryCreateCFProperty | `IOPlatformSerialNumber`, `IOPlatformUUID`, `target-type` | `serial`, `idfv`, `model` |

Không hook `sysctl`/`uname` — nên `hw.machine` vẫn là giá trị thật của máy.
Muốn fake sâu hơn ở tầng sysctl thì phải thêm hook (rủi ro cao hơn) — bản này cố tình không làm.

## App UI

### Applications
- Lấy danh sách qua `LSApplicationWorkspace allInstalledApplications` (objc runtime).
- Chỉ hiện app thứ 3 (bỏ `com.apple.*` và chính DCPApp).
- Mỗi dòng: icon + tên + bundle id + `UISwitch`.
- Bật/tắt ghi ngay `EnabledApps` (`NSArray` bundle id) vào CFPreferences và `AppSynchronize`.
- Nút **Clear** trên nav bar.

### Spoof Profile
- Model / Serial / IDFV hiện tại.

### Actions
- **Random All**: random model (iPhone 7 / 7 Plus / 8 / 8 Plus / X, iOS 15.8),
  serial 12 ký tự, IDFV/IDFA UUID, carrier, lat/lon VN, battery.
  Không đụng `EnabledApps`.
- **Wipe Shopee**: `posix_spawn` `sh -c` xóa Caches/Preferences/Documents/tmp của `com.bee.ios` + `com.shopee.vn`.
- **Backup**: `tar -czf /var/mobile/Documents/DCP-Backup-<timestamp>.tar.gz` (config + Documents Shopee/Bee).
- **Respring**: post Darwin notification `com.outcome.devicechanger.respring`
  **và** chạy `killall -9 SpringBoard` (cùng uid mobile) để respring thực sự chạy.
  Không cần tweak observer toàn cục.

## Áp dụng

Tweak quyết định lúc process khởi động. Sau khi bật app / Random All:

1. Kill app đó khỏi app switcher rồi mở lại, hoặc
2. Bấm **Respring**.

## Build

```sh
export THEOS=$HOME/theos
export THEOS_PACKAGE_SCHEME=rootless
cd DeviceChangerPro
make clean && make package FINALPACKAGE=1
```

`packages/com.outcome.devicechangerpro_5.0.0_iphoneos-arm64.deb`

## Gỡ nếu có sự cố

Giữ volume-up khi boot để vào safe mode (palera1n), rồi:

```sh
dpkg -r com.outcome.devicechangerpro
killall -9 SpringBoard
```

## Giới hạn

- `hw.machine` (sysctl) vẫn thật vì không hook sysctl theo yêu cầu an toàn.
- App muốn fake phải được bật trong danh sách **và** được khởi động lại.
- iOS 15.8 / palera1n rootless; model giới hạn trong iPhone 7 / 8 / X.
