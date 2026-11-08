# LiDARScanner

**iPhone／iPad 的 LiDAR 空間掃描工具，提供 RoomPlan 房間掃描與彩色點雲掃描兩種模式。**

![Version](https://img.shields.io/badge/version-0.1.0-blue)
![Status](https://img.shields.io/badge/status-preview-orange)
![Platform](https://img.shields.io/badge/platform-iOS%2018%2B-lightgrey)

> 目前為開發預覽版。掃描完成後請先匯出檔案再離開結果頁；目前尚無專案自動儲存與重新開啟功能。

## 版本資訊

| 項目 | 內容 |
| --- | --- |
| App 版本 | `0.1.0` |
| Build | `1` |
| 階段 | 開發預覽版（Preview） |
| 最低系統 | iOS／iPadOS 18.0 |
| 掃描硬體 | 具備 LiDAR 的 iPhone Pro／Pro Max 或 iPad Pro |
| 開發技術 | Swift、UIKit、ARKit、SceneKit、RoomPlan |
| 第三方依賴 | ZIPFoundation `0.9.20`（Swift Package Manager） |

版本號記錄於 [VERSION](VERSION)，App 版本設定同步於 Xcode 專案。版本變更請見 [CHANGELOG.md](CHANGELOG.md)，協作方式請見 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 功能

| 功能 | RoomPlan 房間掃描 | Point Cloud 點雲掃描 |
| --- | --- | --- |
| 掃描結果 | 帶有構件分類的房間結構 | 彩色點雲與 ARKit 表面網格（Mesh） |
| 檢視方式 | 3D 模型、2D 平面圖、構件清單 | 點雲、Mesh、疊合、2D／3D 視角 |
| 尺寸資訊 | 牆長、門窗寬度、構件高度 | 點選／拖曳量測，自由／水平／垂直距離 |
| 操作 | 完成、重掃、縮放平面圖、選取構件 | 自動／手動收點、暫停／繼續、掃描品質檢查 |
| 匯出 | USDZ、JSON、PDF、PNG、ZIP | 彩色點雲 PLY、Mesh PLY、Metadata ZIP |

RoomPlan 平面圖會為牆、門、窗、開口加入編號：

- `W1`、`W2`…：牆。
- `D1`、`D2`…：門。
- `F1`、`F2`…：窗。
- `O1`、`O2`…：開口。

構件位置與尺寸來自 RoomPlan；平面圖使用構件變換矩陣，將端點投影到 XZ 水平面。PDF 與 PNG 使用同一套繪圖程式，PDF 另外提供分頁的構件尺寸表。

## 開始使用

1. 啟動 App，在首頁選擇 **RoomPlan 房間掃描** 或 **Point Cloud 點雲掃描**。
2. 第一次使用時允許相機權限。
3. 慢慢移動裝置，掃過牆面、門窗與牆角；點雲模式可使用「＋」手動補點。
4. 按「完成掃描」，進入結果頁檢視模型或平面圖。
5. 點選「匯出／輸出模型」，透過系統分享選單儲存到「檔案」或傳送。

兩種模式各自執行掃描，切換模式需返回首頁。此版本未提供一次掃描同時取得 RoomPlan 結構與完整彩色點雲的整合流程。

## 匯出檔案

### RoomPlan

「全部打包 ZIP」包含以下檔案；也能個別分享：

| 檔名 | 用途 |
| --- | --- |
| `room.usdz` | RoomPlan 原生 Mesh 3D 模型 |
| `room.json` | 原始 `CapturedRoom` 結構資料 |
| `floorplan.pdf` | 有編號、尺寸與構件尺寸表的平面圖 |
| `floorplan.png` | 有編號與尺寸的 `2200 × 1640` 圖片 |

RoomPlan 匯出可獨立使用，不需要先掃描點雲或 ARKit Mesh。

### Point Cloud

點雲分享流程會產生 ZIP，主要包含：

- `pointcloud.ply`：含 RGB 顏色的 Binary Little Endian 點雲。
- `mesh.ply`：轉換到 ARKit 世界座標的三角網格。
- `metadata.json`：裝置、版本、掃描時間、幾何統計與品質資訊。

此模式目前要求同時有點雲與可用的 Mesh 才能輸出完整資料包。既有「開啟舊檔」支援 Binary Little Endian PLY，以及符合本專案結構的舊版 `.scan`／JSON 點雲；尚不支援將 ZIP 或 RoomPlan JSON 還原成可繼續編輯的專案。

## 在 Mac 編譯與執行

### 開發環境

- macOS 與 Xcode；專案使用 Xcode 16 引入的同步資料夾格式，需 Xcode 16 或更新版本。
- 支援 iOS 18 或更新版本的 SDK。
- 實際 LiDAR 掃描需要支援的 iPhone／iPad，相機權限及裝置開發設定。

### 設定方式

1. 從 GitHub 複製本儲存庫，開啟 `LiDARScanner.xcodeproj`。
2. 讓 Xcode 透過 Swift Package Manager 解析 ZIPFoundation。
3. 選擇共用 scheme：`LiDARScanner`。
4. 在 App target 的 **Signing & Capabilities** 選擇自己的開發團隊；必要時使用自己的 Bundle Identifier。
5. 選擇已配對的 LiDAR 裝置，按 Run。

只檢查模擬器版本是否能編譯，可以執行：

```sh
xcodebuild -project LiDARScanner.xcodeproj \
  -scheme LiDARScanner \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -jobs 2 CODE_SIGNING_ALLOWED=NO build
```

`CODE_SIGNING_ALLOWED=NO` 用於上述模擬器編譯檢查；部署至實體裝置仍需正常的簽署與佈建。

## Windows 查看與修改程式

Windows 可以用 GitHub 網頁閱讀、編輯程式，或使用 GitHub Desktop 複製儲存庫，再以 VS Code 編輯 Swift、文件與專案設定。

**目前這是 iOS App。Windows 可以編輯原始碼，無法直接編譯／執行 UIKit、ARKit 與 RoomPlan 的掃描功能，也無法用這個專案產生 Windows 應用程式。** 安裝至 iPad 與 iOS 編譯驗證仍需 Mac／Xcode。

建議流程：開始修改前 Pull 最新版本 → 建立分支 → 修改並 Commit／Push → 建立 Pull Request → 在 Mac 編譯並驗證 → 合併後兩台電腦再 Pull。

`.gitattributes` 統一文字換行；`.gitignore` 排除 Xcode 個人設定、編譯產物與本機掃描輸出。新增在 `LiDARScanner/` 內的 Swift 檔案會由 Xcode 同步資料夾納入，通常不需要逐一修改 `project.pbxproj`。

## 測試與模擬器預覽

- `LiDARScannerTests`：端點投影、無效幾何排除、門窗選取、PDF／PNG 匯出與尺寸表分頁，共 6 項測試。
- `LiDARScannerUITests`：模式首頁、3D／2D／構件清單切換、旋轉與 PDF 分享，共 3 項功能測試；另保留 Xcode 的啟動測試。

在 Xcode 選擇可用模擬器後，使用 **Product → Test**。記憶體較小的 Mac 可關閉平行測試，使用單台模擬器依序執行。

Debug 版本可在 scheme 的 **Arguments Passed On Launch** 加入：

```text
--roomplan-preview
```

此參數以固定的範例幾何直接開啟結果頁，供版面與平面圖輸出測試使用。預覽僅提供 PDF／PNG 匯出，沒有真實掃描資料的 USDZ／RoomPlan JSON；不會冒充實際的 RoomPlan 結果。

功能測試使用模擬器與固定資料；實際辨識、USDZ 內容、長時間掃描、兩種模式的相機切換及量測誤差仍需在 LiDAR 實機驗證。

## 目前限制與後續方向

- 以單一房間與直線構件為主；曲面在平面圖以直線近似，並顯示提示。
- 平面圖線條粗細用於區分類別，不代表量測到的牆厚；門的開啟方向未標示。
- 尚無牆、門窗位置與尺寸的手動編輯，也沒有多房間／多樓層合併。
- 尚無專案列表、自動儲存與重新開啟功能，離開結果頁前請先匯出。
- 尺寸與 QA 指標為掃描估計及操作提示，沒有經過精度校正或與 Polycam 的對照測試。

後續優先方向為專案保存、平面圖修正與註記，以及 DXF／SVG 匯出。這些為規劃項目，尚未實作。

## 程式架構

| 檔案 | 職責 |
| --- | --- |
| `ScanModeViewController.swift` | 模式首頁、硬體支援與相機權限 |
| `RoomPlanScanViewController.swift` | 獨立 RoomPlan 掃描與結果導覽 |
| `RoomPlanResultViewController.swift` | 3D、平面圖、構件清單與分享 |
| `FloorPlanDocument.swift` | 構件資料、編號與公尺座標投影 |
| `FloorPlanRenderer.swift` | 畫面／PDF／PNG 共用繪圖與構件選取 |
| `RoomPlanExportManager.swift` | RoomPlan 模型、資料、平面圖與 ZIP 輸出 |
| `ViewController.swift` | 點雲掃描、檢視、量測與輸出協調 |
| `LiDARScanner.swift` | 深度與相機顏色轉換為世界座標點雲 |
| `MeshDataManager.swift` | Mesh 保存、幾何檢查與 PLY 輸出 |
| `ScanBundleManager.swift` | 點雲／Mesh／Metadata 資料包 |

## 授權與第三方元件

本專案目前尚未指定開源授權。第三方元件依其各自授權使用，請見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。Apple 系統框架隨 Apple SDK 提供，不包含於本儲存庫內。
