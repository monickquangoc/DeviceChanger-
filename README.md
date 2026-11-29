# DeviceChanger Pro 3.0 — rootless (iPhone 7, iOS 15.8, Dopamine 2 / ElleKit)

Bản viết lại toàn bộ, tập trung vào 2 việc: **spoof đúng khung phần cứng thật** và **ẩn dấu vết jailbreak** đủ sâu để Shopee/Bee không bắt được.

## Vì sao bản 2.0 không qua Shopee

- Fake iPhone 15 Pro Max (A17) trong khi máy là iPhone 7 (A10) → lệch chip, lệch core, lệch RAM.
- Không ẩn đường dẫn JB (`/var/jb`, `/var/lib/dpkg`, Cydia...) → check path là dính.
- Không ẩn `P_TRACED` / `CS_DEBUGGED` → check debug là dính.
- Không ẩn `_dyld_get_image_name` → thấy `DCPTweak.dylib`, `ElleKit`, `Substrate`.

## Bản 3.0 sửa gì

### 1. Spoof trong khung phần cứng cho phép

Chỉ các model sau, kèm board / số core / RAM / iOS đồng bộ:

| Model | Tên | Board | Core | RAM | iOS |
|-------|-----|-------|------|-----|-----|
| iPhone9,1 | iPhone 7 | D10AP | 2 | 2GB | 15.8 |
| iPhone9,3 | iPhone 7 Plus | D11AP | 2 | 3GB | 15.8 |
| iPhone10,1 | iPhone 8 | D20AP | 6 | 2GB | 15.8 |
| iPhone10,2 | iPhone 8 Plus | D21AP | 6 | 3GB | 15.8 |
| iPhone10,3 | iPhone X | D22AP | 6 | 3GB | 15.8 |

`sysctlbyname` trả đúng `hw.machine`, `hw.model`, `hw.ncpu`, `hw.memsize` theo model đã chọn → không còn mâu thuẫn "A17 mà 2 core".

> Muốn **tuyệt đối không lệch phần cứng**: chọn `iPhone9,1` (đúng máy iPhone 7 thật, A10/2GB/2 core). Các model 8/X chỉ đổi model + RAM/core cho khớp, nhưng GPU/Metal device name vẫn là A10 — check cực sâu mới thấy.

### 2. Anti-Jailbreak (bật/tắt bằng switch "Hide Jailbreak")

Ẩn path (`stat`, `lstat`, `stat$INODE64`, `access`, `fopen`, `opendir`, `dlopen`, `NSFileManager fileExistsAtPath:`):

```
/var/jb                     /var/lib/dpkg            /var/cache/apt
/var/lib/apt                /etc/apt                 /var/lib/cydia
/var/lib/sileo              /var/mobile/Library/Sileo
/var/mobile/Library/Cydia   /Applications/Cydia.app  /Applications/Sileo.app
/Applications/Zebra.app     /usr/sbin/sshd           /usr/bin/ssh
/usr/bin/ssh-keygen         /bin/bash                /bin/sh
/.installed_dopamine        /private/preboot         /Library/MobileSubstrate
Substrate / substrate       ElleKit / ellekit        /usr/lib/libhooker
/usr/lib/libsubstitute      /usr/lib/libellekit      TweakInject
.jbroot                     devicechangerpro
```

Anti-debug:

- `sysctl(KERN_PROC_PID)` → xóa cờ `P_TRACED`
- `csops(CS_OPS_STATUS)` → xóa `CS_DEBUGGED` + `CS_GET_TASK_ALLOW`
- `getenv("DYLD_INSERT_LIBRARIES" / "DYLD_FORCE_FLAT_NAMESPACE" / "JAILBREAK")` → NULL
- `_dyld_get_image_name` → ẩn tên dylib có path JB

**Không hide trong chính tool của JB**: process có executable path bắt đầu `/var/jb`, `/private/preboot`, hoặc tên nằm trong allowlist (`DCPApp`, `dpkg`, `apt`, `sh`, `SpringBoard`, `Preferences`...) — tránh tự bắn chân (dpkg/sh không chạy được, icon không load).

### 3. App UI

- `CFPreferencesSetAppValue` / `CFPreferencesAppSynchronize` (không `writeToFile`, không `system()`).
- **Random All**: random trong 5 model trên + serial 12 ký tự + UDID 40 hex + ECID + IDFV/IDFA + carrier + lat/lon VN + battery.
- **Wipe Shopee**: `posix_spawn` chạy `sh -c` xóa `Library/Caches`, `Library/Preferences`, `Documents`, `tmp` của `com.bee.ios` + `com.shopee.vn`.
- **Backup**: `tar -czf /var/mobile/Documents/DCP-Backup-<timestamp>.tar.gz` (config + Documents của Shopee/Bee) cũng qua `posix_spawn`.
- **Respring**: post Darwin notification.

### 4. AppDelegate — API cho AutoTouch/Lua

App nghe Darwin notification `com.outcome.devicechanger.randomize`:

```lua
-- AutoTouch / Lua
notify_post("com.outcome.devicechanger.randomize")
```

App tự random + lưu + post `configchanged` (không tự respring; gọi thêm `notify_post("com.outcome.devicechanger.respring")` nếu muốn).

## Cấu trúc

```
DeviceChangerPro/
├── Tweak.xm
├── RootViewController.h/.m
├── AppDelegate.h/.m
├── main.m
├── Info.plist
├── DCPTweak.plist          # rỗng = inject mọi process
├── Makefile
├── control
├── entitlements.plist      # platform-application + no-sandbox
└── layout/DEBIAN/postinst  # uicache + respring + kill lockdownd
```

## Build

```sh
export THEOS=$HOME/theos
export THEOS_PACKAGE_SCHEME=rootless
cd DeviceChangerPro
make clean && make package FINALPACKAGE=1
```

Ra `packages/com.outcome.devicechangerpro_3.0.0_iphoneos-arm64.deb`.

## Cài & kiểm tra

```sh
scp packages/*.deb root@<iphone-ip>:/var/mobile/
ssh root@<iphone-ip> "dpkg -i /var/mobile/com.outcome.devicechangerpro_3.0.0_iphoneos-arm64.deb"
```

1. Mở app → chọn model (khuyến nghị iPhone9,1) → **Random All** → **Respring**
2. Settings > About: Model Name / Serial đổi, không crash
3. Shopee: mở app, check login/device info — nếu vẫn bị đánh dấu:
   - Bấm **Wipe Shopee** rồi mở lại
   - Kiểm tra `Hide Jailbreak` đang bật
4. 3uTools: Serial/Model khớp (postinst đã kill lockdownd để respawn bản inject)

## Troubleshooting

**App/Shopee crash ngay khi mở:** tắt `Hide Jailbreak` trong app; nếu vẫn crash, gỡ tweak:
```sh
dpkg -r com.outcome.devicechangerpro && killall -9 SpringBoard
```

**Wipe/Backup báo lỗi spawn:** app chưa được nhận entitlements `no-sandbox`. Kiểm tra:
```sh
ldid -e /var/jb/Applications/DCPApp.app/DCPApp
```
phải thấy `platform-application` + `com.apple.private.security.no-sandbox`.

**Loader không inject (plist rỗng bị bỏ qua):** thay `DCPTweak.plist` bằng filter tường minh:
```xml
<key>Filter</key>
<dict>
  <key>Executables</key>
  <array><string>lockdownd</string><string>usbmuxd</string></array>
</dict>
```
(khi đó thêm `Bundles` cho app cần hook).

**Shopee vẫn thấy JB:** kiểm tra theo thứ tự — `HideJB` bật chưa, process Shopee có bị allowlist nhầm không (xem `DCPExecutablePath`), và Shopee có dùng `kern.secure_kernel`/`csr_active_config` không (mấy key này chưa hook vì dễ vỡ hệ thống).

## Giới hạn thật (nói trước cho khỏi bất ngờ)

- Không fake được `hw.cputype` / Metal GPU name / iBoot info. Chọn `iPhone9,1` là khớp 100% phần cứng thật.
- StoreKit/Apple ID risk: serial fake có thể làm lệch dữ liệu máy với tài khoản — đây là lý do nên dùng model gần nhất với máy thật.
- Tweak inject mọi process → nếu có app/daemon không hợp, tắt `HideJB` hoặc gỡ deb bằng lệnh ở trên.
