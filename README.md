# YoutubeCarplay

App iOS phát YouTube cho Apple CarPlay, dùng **WKWebView + YouTube IFrame Player API**.
Có ba chế độ hiển thị trên xe:

- **Chế độ màn hình xe (mặc định, target `YoutubeCarplay`, giống APTV):** CarPlay cấp cho app một
  `UIWindowScene` thường (role `UIWindowSceneSessionRoleCarPlay`). App tự vẽ giao diện cảm ứng và
  player YouTube lên màn hình xe. Cần entitlement CarPlay video + audio và **iOS 26.4 trở lên**.
- **Chế độ cửa sổ bản đồ (target `YoutubeCarplayNav`, giống CarTube):** player được vẽ vào
  `CPWindow` của app bản đồ. Trên CarPlay Simulator, CarPlay đóng app khi có WebView trong cửa sổ này.
- **Chế độ template (chính thức):** chọn video trên màn hình xe, hình được đẩy lên bằng
  **AirPlay video** (tính năng "video in car" của CarPlay, chỉ khi xe đang đỗ).

> ⚠️ Code này chưa được build: nó được viết trong môi trường Linux, không có Xcode.
> Hãy build và test trên máy Mac trước khi dùng.

## 1. CarPlay có cho phát video không?

| Cách | Có chạy được không | Ghi chú |
|---|---|---|
| Vẽ `WKWebView` / `UIView` tuỳ ý lên màn hình CarPlay | ❌ Không (API công khai) | App bên thứ ba chỉ được dùng **template** của Apple (list, grid, now playing…). Không có template nào chứa web view. |
| Dùng entitlement **navigation** rồi nhét `WKWebView` vào `CPWindow` | ⚠️ Chỉ chạy trên Simulator / bản tự cài | Apple không cấp entitlement này cho app không phải bản đồ, và sẽ từ chối trên App Store. Các app như CarTube/APTV dùng thủ thuật hoặc API riêng; theo tin tức, APTV đã bị Apple chặn từ iOS 27.2. |
| **CarPlay video app** (`com.apple.developer.carplay-video`) + **AirPlay video** | ✅ Đây là cách chính thức | Template để duyệt video trên màn hình xe; hình được truyền qua AirPlay. Chỉ chạy khi **xe đỗ**, và chỉ trên **xe có hỗ trợ "video in car"**. Theo WWDC26 thì cần iOS 27. |

App hỗ trợ cả cách 2 và cách 3. Ở cách 3, phần "nền webview" vẫn giữ nguyên: WebKit hỗ trợ AirPlay cho thẻ
`<video>`, nên video YouTube chạy trong `WKWebView` trên iPhone có thể được AirPlay lên màn hình xe.

```
┌──────────── iPhone ────────────┐         ┌──────── Màn hình CarPlay ───────┐
│ WKWebView                      │         │ CPTabBarTemplate                │
│  └ YouTube IFrame Player API   │──AirPlay video──▶ (video toàn màn hình,    │
│ PlayerController (JS bridge)   │         │    khi xe đỗ)                   │
│ DrivingMonitor (tốc độ GPS)    │◀─lệnh───│ CPListTemplate: Yêu thích/Lịch sử│
│ MPRemoteCommandCenter          │         │ CPNowPlayingTemplate            │
└────────────────────────────────┘         └─────────────────────────────────┘
```

## 2. Cấu trúc code

| File | Vai trò |
|---|---|
| `Player/PlayerHTML.swift` | Trang HTML dùng YouTube IFrame API, và script cho phép AirPlay trên thẻ `<video>` trong iframe |
| `Player/PlayerController.swift` | `WKWebView` dùng chung, cầu nối JS ↔ Swift, hàng đợi phát, Now Playing, nút điều khiển trên vô-lăng/màn hình xe |
| `CarPlay/CarPlaySceneDelegate.swift` | Giao diện CarPlay, 2 chế độ: cửa sổ (`CPWindow` + `CPMapTemplate`, video toàn màn hình) và template (tab Trang chủ / Yêu thích / Lịch sử + Now Playing) |
| `CarPlay/CarScreenSceneDelegate.swift`, `CarPlay/CarScreenView.swift` | Chế độ màn hình xe (giống APTV): scene `UIWindowScene` trên CarPlay và giao diện SwiftUI cảm ứng trên xe |
| `CarPlay/CarVideoViewController.swift` | Màn hình video trên xe ở chế độ cửa sổ, kèm lớp che khi xe đang chạy |
| `Safety/DrivingMonitor.swift` | Dùng tốc độ GPS: tự dừng video khi xe chạy trên ~10 km/h |
| `UI/ContentView.swift` | Giao diện iPhone: trình phát, nút AirPlay (`AVRoutePickerView`), dán link, tìm kiếm |
| `Library/InnerTubeClient.swift` | Gọi API nội bộ mà web youtube.com dùng (`/youtubei/v1/search`, `/next`): tìm theo tên, video liên quan, gợi ý từ khoá. Không cần API key |
| `Library/HomeFeed.swift` | Trang chủ: "Dành cho bạn" (video liên quan tới lịch sử xem) và các chip chủ đề (Âm nhạc, Tin tức, Trực tiếp…) |
| `Library/SearchModel.swift` | Ô tìm kiếm: gợi ý khi gõ, kết quả theo tên, tải thêm khi cuộn |
| `Library/*` (còn lại) | Model video, lưu yêu thích/lịch sử, cache ảnh thumbnail |
| `project.yml` | File cấu hình XcodeGen: Info.plist, scene CarPlay, entitlement |

## 3. Build

```bash
brew install xcodegen
```

```bash
xcodegen && open YoutubeCarplay.xcodeproj
```

1. Mở `project.yml`, điền `DEVELOPMENT_TEAM` (Team ID, xem trong Xcode ▸ Settings ▸ Accounts),
   rồi chạy lại `xcodegen`. Bundle ID mặc định là `duckky.lab.youtubecarplay`; nếu Xcode báo
   "not available" thì đổi `PRODUCT_BUNDLE_IDENTIFIER` thành tên khác theo dạng `duckky.lab.xxx`.
2. Tìm kiếm không cần API key: app gọi cùng API mà trang web youtube.com dùng.
3. **Test trên Simulator:** chạy app, rồi mở *I/O ▸ External Displays ▸ CarPlay* (hoặc dùng
   app *CarPlay Simulator* trong Additional Tools for Xcode). Simulator chấp nhận entitlement
   mà không cần Apple duyệt.
4. **Chạy trên iPhone thật (chế độ template):** cần Apple cấp `com.apple.developer.carplay-video` cho team
   (gửi yêu cầu ở https://developer.apple.com/contact/carplay/). Trong lúc chờ, entitlement chỉ
   được gắn vào bản build Simulator (`CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]`), nên bản
   cho iPhone vẫn ký và cài được, nhưng app **chưa hiện trên CarPlay**. Khi đã được cấp, bỏ phần
   `[sdk=iphonesimulator*]` trong `project.yml` rồi chạy lại `xcodegen`.

## 4. Chế độ màn hình xe (giống APTV) – mặc định

Cách APTV hiển thị trình duyệt trên CarPlay: app có entitlement `com.apple.developer.carplay-video`
**và** `com.apple.developer.carplay-audio` (thiếu audio thì app không hiện trên xe) khai báo một scene
`UIWindowSceneSessionRoleCarPlay` với class `UIWindowScene` trong Info.plist. Từ iOS 26.4, CarPlay
tạo scene này thay vì template, nên mọi thứ UIKit/SwiftUI vẽ (kể cả `WKWebView`) đều hiện trên xe
và nhận cảm ứng từ màn hình xe.

- Code: `CarPlay/CarScreenSceneDelegate.swift` (scene), `CarPlay/CarScreenView.swift` (giao diện
  SwiftUI trên xe: danh sách Trang chủ / Tìm kiếm / Yêu thích / Lịch sử, player toàn màn hình, nút
  điều khiển tự ẩn, che màn hình khi xe chạy).
- Entitlement: `Resources/CarPlayVideoWindow.entitlements`, chỉ gắn vào bản build Simulator.
- **Simulator:** cần runtime **iOS 26.4 trở lên**. Chọn scheme `YoutubeCarplay`, chạy, mở
  *I/O ▸ External Displays ▸ CarPlay*, bấm icon app. Log có dòng `[CarScreen] willConnect…`.
- **iPhone thật:** Apple phải cấp 2 entitlement trên cho team, hoặc cài bản tự ký có entitlement
  (`./scripts/build-trollstore.sh`, chỉ khi có TrollStore). iPhone cũng phải chạy iOS 26.4 trở lên.

## 5. Chế độ cửa sổ bản đồ: video toàn màn hình trên CarPlay (giống CarTube)

Target `YoutubeCarplayNav`. Trên CarPlay Simulator, CarPlay đóng app ngay khi `WKWebView` được đưa
vào `CPWindow`; giữ lại để tham khảo.

App có entitlement `com.apple.developer.carplay-maps` (dành cho app bản đồ) sẽ được CarPlay cấp
một `CPWindow` để vẽ tự do. App chuyển chính `WKWebView` đang phát YouTube vào cửa sổ đó, nên video
hiện **toàn màn hình trên màn hình xe** và vẫn phát liên tục. Trên iPhone chỉ còn dòng
"Video đang phát trên màn hình CarPlay".

```
┌──────── iPhone ────────┐            ┌──────────── Màn hình CarPlay ────────────┐
│ PlayerController       │  WKWebView │ CPWindow ▸ CarVideoViewController        │
│  (một WKWebView duy    │ ─────────▶ │   └ YouTube player, toàn màn hình        │
│   nhất, được chuyển    │            │ CPMapTemplate (tự ẩn sau vài giây):      │
│   qua lại giữa 2 màn)  │            │   ☰ Danh sách · ♡ Thích                  │
│ DrivingMonitor         │            │   ⟲10  ⏮  ⏯  ⏭                          │
└────────────────────────┘            └──────────────────────────────────────────┘
```

- **Điều khiển trên xe:** chạm vào màn hình để hiện nút. Bấm *☰ Danh sách* để mở Trang chủ,
  Yêu thích, Lịch sử; chọn một video là quay về màn hình video. Nút vô-lăng vẫn dùng được.
- **An toàn:** khi xe chạy (tốc độ GPS trên khoảng 10 km/h), video bị che và tạm dừng.
- **Simulator:** chọn scheme `YoutubeCarplayNav` (dùng `CarPlayWindow.entitlements`). Chạy app, mở
  *I/O ▸ External Displays ▸ CarPlay*, rồi chọn app trên màn hình CarPlay.
  Muốn thử cảnh báo khi xe chạy: *Features ▸ Location ▸ Freeway Drive*.
- **Trên xe thật (ví dụ VinFast VF5):** Apple không cấp `carplay-maps` cho app này, nên Xcode
  không ký được bản cài thường. Cách duy nhất là **TrollStore**:
  1. Kiểm tra iPhone có cài được TrollStore không. TrollStore chỉ chạy trên một số bản iOS:
     14.0 – 16.6.1, 16.7 RC và 17.0. Từ 17.0.1 trở lên thì không dùng được.
  2. Trên Mac: `brew install xcodegen ldid`, rồi chạy `./scripts/build-trollstore.sh nav`.
  3. AirDrop file `build/YoutubeCarplay.tipa` sang iPhone và mở bằng TrollStore.
  4. Cắm CarPlay: app hiện trên màn hình xe như một app bản đồ.
- **Chuyển sang chế độ template:** trong target `YoutubeCarplayNav` của `project.yml`, đổi
  `CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]` sang `YoutubeCarplay.entitlements`.

## 6. Cách dùng trong xe (chế độ template)

1. Trên iPhone: dán link hoặc tìm video, bấm ♥ để thêm vào **Yêu thích**.
2. Trên màn hình CarPlay: mở app ▸ chọn video. Nút trên vô-lăng dùng để play/pause/next.
3. Nếu hình chưa lên màn hình xe: bấm nút **AirPlay** trên iPhone ▸ chọn màn hình xe.
4. Khi xe chạy, app dừng video và hiện cảnh báo. Xe cũng tự tắt video khi chạy.

## 7. Rủi ro và việc cần kiểm tra trên thiết bị thật

- **AirPlay từ iframe YouTube:** thẻ `<video>` nằm trong iframe của youtube.com. Việc YouTube
  có cho AirPlay video trong player nhúng hay không (MSE / ManagedMediaSource) **phải test trên
  thiết bị thật**. Nếu không được, có hai hướng: (a) dùng nút AirPlay trong chế độ toàn màn hình
  của player, (b) mở trang `youtube.com/embed/ID` trực tiếp trong `WKWebView` (kèm header
  `Referer`) để điều khiển thẻ `<video>` trực tiếp.
- **API mới cho CarPlay video app (iOS 27):** WWDC26 có giới thiệu thêm `CPPlaybackConfiguration`,
  `CPSessionConfiguration.supportsVideoPlayback` và chuyển sang trình phát của hệ thống. Code này
  chỉ dùng các template đã có từ iOS 14 để chắc chắn build được; khi có Xcode mới, nên thêm phần
  kiểm tra `supportsVideoPlayback` (xem WWDC26 session 212).
- **Tìm kiếm dùng API không chính thức:** `/youtubei/v1` không có tài liệu công khai và không nằm
  trong điều khoản API của YouTube; YouTube có thể đổi bất cứ lúc nào. Nếu tìm kiếm trả về rỗng,
  cập nhật `clientVersion` hoặc `InnerTubeParser` trong `InnerTubeClient.swift`.
- **Điều khoản YouTube & App Store:** chỉ dùng player nhúng chính thức. Không tách link stream,
  không phát nền khi không AirPlay, không chặn quảng cáo. Apple khó duyệt một app YouTube
  của bên thứ ba lên App Store; dự án này phù hợp để dùng cá nhân hoặc học hỏi.
- **Xe hỗ trợ:** "video in car" do từng hãng xe bật. Nhiều xe hiện chưa hỗ trợ.
- **An toàn:** chỉ xem video khi xe đã đỗ. Ngưỡng tốc độ GPS nằm trong `DrivingMonitor`.

## Tham khảo

- Apple – CarPlay video apps: https://developer.apple.com/documentation/carplay/video
- WWDC26 session 212: https://developer.apple.com/videos/play/wwdc2026/212/
- YouTube IFrame Player API: https://developers.google.com/youtube/iframe_api_reference
