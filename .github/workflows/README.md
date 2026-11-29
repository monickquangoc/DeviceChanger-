# DeviceChanger Pro 4.0 — PER-APP SPOOFING (palera1n rootless, iOS 15.8)

Bản 3.0 crash Sileo vì hook `stat/fopen/access/...` toàn hệ thống và không có bộ lọc app.
Bản 4.0 đổi hoàn toàn kiến trúc: **tweak chỉ cài hook khi app nằm trong danh sách bạn chọn**.

## Cơ chế (quan trọng)

```
dylib load vào mọi process
        │
        ▼
constructor chạy:
  1. bid = [[NSBundle mainBundle] bundleIdentifier]
  2. bid rỗng (daemon)            -> return
  3. bid bắt đầu "com.apple."     -> return   (Settings, SpringBoard, Safari...)
  4. bid KHÔNG có trong EnabledApps -> return  (Sileo, Cydia, app chưa chọn)
  5. bid có trong EnabledApps     -> DCPInstallHooks()
```

Bước 2–4 là `return` thuần, **không MSHookMessageEx, không MSHookFunction, không swizzle**.
Vì vậy Sileo và mọi app không chọn chạy đúng như chưa cài tweak.

Hook chỉ trong app được chọn:

- `UIDevice`: name, systemVersion, model, localizedModel, identifierForVendor, batteryLevel, batteryState
- `ASIdentifierManager`: advertisingIdentifier
- `CLLocationManager`: location, startUpdatingLocation
- `CTCarrier`: carrierName
- `MGCopyAnswer`: SerialNumber, ProductType, ProductVersion, UserAssignedDeviceName, UniqueDeviceID, MarketingName
- `IORegistryEntryCreateCFProperty`: IOPlatformSerialNumber, IOPlatformUUID, target-type, IOPlatformECID
- `sysctlbyname`: hw.machine, hw.model, hw.ncpu, hw.memsize

**Đã xóa sạch**: hook `stat`, `lstat`, `access`, `fopen`, `opendir`, `dlopen`, `getenv`,
`sysctl`, `csops`, `_dyld_get_image_name`, toàn bộ anti-jailbreak.

> Observer `com.outcome.devicechanger.respring` được đăng ký ở mọi process
> (chỉ là notification, không swizzle); callback chỉ `exit(0)` khi là SpringBoard.
> Đây là cách nút Respring hoạt động, không ảnh hưởng app khác.

## App UI

### Section Applications
- Danh sách app lấy từ `LSApplicationWorkspace allInstalledApplications` (qua objc runtime).
- Chỉ hiện app thứ 3 (bỏ `com.apple.*`, bỏ chính DCPApp).
- Mỗi dòng: icon + tên + bundle id + `UISwitch`.
- Bật/tắt → ghi ngay `EnabledApps` (NSArray bundle id) vào CFPreferences domain
  `com.outcome.devicechangerpro`, rồi `CFPreferencesAppSynchronize`.
- Nút **Clear** trên nav bar để bỏ chọn tất cả.

### Section Spoof Profile
- Model / Serial / IDFV hiện tại (đọc từ CFPreferences).

### Section Actions
- **Random All**: random model (chỉ iPhone 7 / 7 Plus / 8 / 8 Plus / X, kèm board, core, RAM, iOS 15.8),
  serial 12 ký tự, UDID 40 hex, ECID, IDFV/IDFA, carrier, lat/lon VN, battery.
  **Không đụng `EnabledApps`.**
- **Wipe Shopee**: `posix_spawn` `sh -c` xóa Caches/Preferences/Documents/tmp của `com.bee.ios` + `com.shopee.vn`.
- **Backup**: tar.gz vào `/var/mobile/Documents/DCP-Backup-<timestamp>.tar.gz` (config + Documents Shopee/Bee).
- **Respring**: post Darwin notification `com.outcome.devicechanger.respring`.

## Áp dụng thay đổi

Tweak quyết định hook lúc **process khởi động**. Sau khi bật/tắt app hoặc Random All:

1. Tắt app đó khỏi app switcher rồi mở lại, **hoặc**
2. Bấm **Respring** (kill cùng lúc mọi app đang chạy).

## Build

```sh
export THEOS=$HOME/theos
export THEOS_PACKAGE_SCHEME=rootless
cd DeviceChangerPro
make clean && make package FINALPACKAGE=1
```

Ra `packages/com.outcome.devicechangerpro_4.0.0_iphoneos-arm64.deb`.

## Kiểm tra an toàn sau khi cài

```sh
# 1. Sileo mở bình thường, không văng
# 2. App chưa chọn (vd Zalo) mở bình thường
# 3. Bật Shopee trong app -> kill Shopee -> mở lại -> kiểm tra Settings/Shopee info
# 4. plutil xem EnabledApps
plutil -p /var/mobile/Library/Preferences/com.outcome.devicechangerpro.plist
```

Nếu có app lạ văng sau khi bật nó: tắt switch của app đó, hoặc Clear, rồi kill app đó.
Tweak không hook gì ngoài danh sách nên không thể làm văng app không chọn.

## Gỡ

```sh
dpkg -r com.outcome.devicechangerpro
killall -9 SpringBoard
```
