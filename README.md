# LiDARScanner

**iPhone／iPad 的 LiDAR 空間掃描工具，提供 RoomPlan 房間掃描與彩色點雲掃描兩種模式。**

![Version](https://img.shields.io/badge/version-0.1.0-blue)
![Status](https://img.shields.io/badge/status-preview-orange)
![Platform](https://img.shields.io/badge/platform-iOS%2018%2B-lightgrey)

> 目前為開發預覽版。掃描完成後請先匯出檔案再離開結果頁，可從首頁「開啟舊檔」查看已存結果；目前尚無專案自動儲存與專案列表。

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
| 檢視方式 | 3D 模型、2D 平面圖、前後左右四向立面圖、構件清單 | 點雲、Mesh、疊合、2D／3D 視角 |
| 尺寸資訊 | 牆長、牆高、門窗寬度與高度、相對全室最低牆底的底高／頂高 | 點選／拖曳量測，自由／水平／垂直距離 |
| 操作 | 完成、重掃、縮放平面圖、選取構件 | 自動／手動收點、暫停／繼續、掃描品質檢查 |
| 匯出 | 完整 ZIP、3D 結構模型 DXF、2D 平面圖 DXF | 彩色點雲 PLY、Mesh PLY、Metadata ZIP |
| 開啟舊檔 | ZIP／JSON 還原模型、平面圖、構件清單；DXF 圖形檢視 | ZIP 還原點雲與 Mesh；支援 PLY 與舊版 SCAN／JSON |

RoomPlan 平面圖會為牆、門、窗、開口加入編號：

- `W1`、`W2`…：牆。
- `D1`、`D2`…：門。
- `F1`、`F2`…：窗。
- `O1`、`O2`…：開口。

構件位置與尺寸來自 RoomPlan；平面圖使用構件變換矩陣，將端點投影到 XZ 水平面。ZIP 內的 PDF 與 PNG 使用同一套繪圖程式，PDF 另外提供分頁的構件尺寸表。

RoomPlan 掃描完成後會 **自動辨識靠牆柱、角柱及獨立方柱**，在平面圖標示 C 編號；「柱位與柱距」可檢查、修正或刪除結果。靠牆／角柱以相連短牆、室內凸出及高度辨識，保留可見面與外露範圍；完整柱心與牆內尺寸未知時不當成實測。獨立柱比對同次 Mesh 高低斷面。完整 ZIP 保存 V2 柱資料、來源／確認狀態及 CSV；DXF、PDF、PNG 納入柱輪廓，仍支援舊檔。詳細操作與限制請見 [方柱功能說明](docs/COLUMNS.md)。

結果頁上方的 **傾角** 先以公分數與已觀測高度說明上緣偏移，搭配放大側視示意、垂直參考線及標亮牆面的平面圖方向箭頭，並保留偏垂角度、牆地夾角與主要地坪坡度。可快速換牆，量測品質與完整來源可展開查看。RoomPlan 用於定位牆面與排除門窗、已辨識家具；角度由同次 ARKit Mesh 經 RANSAC 與平面擬合取得。資料不足顯示「未量測」，舊檔沒有傾角記錄時需重新掃描。支援 PDF／CSV 報告及 ZIP 保存重開；示意圖非比例，結果尚未做實機精度校正。操作、演算法與限制請見 [牆面傾角說明](docs/WALL_INCLINATION.md)。

結果頁的 **立面圖** 固定提供 **前、後、左、右** 四個方向，以平面圖上方為前、下方為後，左／右依平面圖；視角為從室內看向該方向，並非地理方位。同方向的多段牆合併顯示，斜牆按方向投影，可出現在相鄰的兩張圖中。支援縮放與點選門窗查看寬、高、底高／頂高；圖面寬度為投影跨度，斜牆原始長度可由構件清單查看。

四張立面圖共用全室最低牆底為 0 m 的高度基準，未經完成地坪校正。牆面朝向由掃描輪廓推定，未封閉的輪廓以房間中心輔助判定，請依現場核對。

立面圖由現有 RoomPlan 資料計算，舊 ZIP／JSON 重新開啟後也可使用。此版立面圖提供 App 內檢視；匯出選單仍為 ZIP、3D 結構模型 DXF、2D 平面圖 DXF，後者維持水平平面圖。

## 開始使用

1. 啟動 App，在首頁選擇 **RoomPlan 房間掃描** 或 **Point Cloud 點雲掃描**。
2. 第一次使用時允許相機權限。
3. 慢慢移動裝置，掃過牆面、門窗與牆角；點雲模式可使用「＋」手動補點。
4. 按「完成掃描」，進入結果頁檢視模型或平面圖。
5. 點選「匯出／輸出模型」，透過系統分享選單儲存到「檔案」或傳送。
6. 日後在首頁點 **開啟舊檔**，選擇儲存的 ZIP、DXF 或既有掃描檔；查看舊檔不會啟動相機。

兩種模式各自執行掃描，切換模式需返回首頁。此版本未提供一次掃描同時取得 RoomPlan 結構與完整彩色點雲的整合流程。

## 匯出檔案

### RoomPlan

匯出選單只提供三個選項：**全部打包 ZIP**、**3D 結構模型.dxf**、**2D 平面圖.dxf**。

「全部打包 ZIP」包含以下完整資料，其中兩份 DXF 也能單獨分享；USDZ、JSON、PDF、PNG 由 ZIP 一併提供：

| 檔名 | 用途 |
| --- | --- |
| `room.usdz` | RoomPlan 原生 Mesh 3D 模型 |
| `3D 結構模型.dxf` | AutoCAD 可讀的 3D 結構面片，包含門窗洞口及構件分層 |
| `2D 平面圖.dxf` | AutoCAD 可編輯的 2D 向量平面圖，圖上標示構件編號，旁附長寬與高度尺寸表 |
| `room.json` | 原始 `CapturedRoom` 結構資料 |
| `floorplan.pdf` | 有編號、尺寸與構件尺寸表的平面圖 |
| `floorplan.png` | 有編號與尺寸的 `2200 × 1640` 圖片 |
| `wall_inclination.json` | 有傾角記錄時附上：量測平面、有效跨度、品質及來源旗標，重開 ZIP 時還原 |
| `wall_inclination.csv`／`wall_inclination.pdf` | 有傾角記錄時附上：逐牆角度與量測品質報告；也可從「傾角」頁分享 |

RoomPlan 匯出可獨立使用，不需要先掃描點雲或 ARKit Mesh。

**要在 AutoCAD 使用，請選擇「3D 結構模型.dxf」或「2D 平面圖.dxf」。** 兩者以毫米為單位、採 DXF 2007 格式；牆、門、窗、開口、標示分別放在 `WALLS`、`DOORS`、`WINDOWS`、`OPENINGS`、`LABELS` 圖層。桌面版 AutoCAD 開啟後可再另存成 DWG，目前 App 不直接輸出 DWG。

3D DXF 是結構面片，未包含家具、牆厚或封閉實體；2D DXF 的尺寸是可編輯文字，未建立關聯式 DIMENSION 物件。詳細座標、洞口處理、使用步驟與限制請見 [AutoCAD 匯出說明](docs/AUTOCAD_EXPORT.md)。

### Point Cloud

點雲分享流程會產生 ZIP，主要包含：

- `pointcloud.ply`：含 RGB 顏色的 Binary Little Endian 點雲。
- `mesh.ply`：轉換到 ARKit 世界座標的三角網格。
- `metadata.json`：裝置、版本、掃描時間、幾何統計與品質資訊。

此模式目前要求同時有點雲與可用的 Mesh 才能輸出完整資料包。首頁「開啟舊檔」可直接讀取 ZIP 中的點雲、RGB 與 Mesh，並切換點雲／Mesh／疊合檢視；也能開啟 Binary Little Endian PLY 及舊版 `.scan`／JSON。舊檔以結果檢視為主，未接續原本的 AR 掃描 Session。

## 開啟已儲存的檔案

首頁提供統一的 **開啟舊檔**，已從點雲掃描頁移除原有入口。

- **RoomPlan 完整 ZIP／原始 JSON**：還原 3D 檢視、2D 平面圖、四向立面圖、構件編號與尺寸，可再次匯出；ZIP 內的 USDZ 優先用於 3D 顯示，無法使用時顯示結構面片。
- **3D／2D DXF**：讀取本 App 匯出的線段、面片、圖層與文字，保持毫米比例；單獨 DXF 不含完整的 RoomPlan 構件資料。
- **點雲 ZIP／PLY／舊版 SCAN、JSON**：保留點位與顏色，ZIP 會一併讀取 Mesh 三角形。
- **USDZ**：單獨查看 3D 模型。

**要完整還原 RoomPlan 結果，請保存並開啟 ZIP。** 讀取時使用私有暫存副本，原檔保持完整；退出檢視後清理該副本。詳細支援範圍與限制請見 [開啟舊檔說明](docs/OPEN_SAVED_FILES.md)。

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

- `LiDARScannerTests`：端點投影、PDF／PNG、DXF 幾何與分層、四向立面投影／多段牆合併／門窗高度及選取、3D 材質實際渲染；另含方柱擬合／缺面拒絕／旋轉輪廓距離、Mesh 切片、柱資料保存及匯出後讀回的尺寸／位置／RGB／Mesh、舊格式、損壞檔案與 ZIP 路徑檢查。
- `LiDARScannerUITests`：首頁、平面／立面／構件切換與旋轉、方柱手動新增／擬合／確認／修改／刪除、無效尺寸拒絕與柱距展示、三項匯出選單、DXF 分享、系統選檔器實際選取、ZIP／DXF 重新開啟與錯誤提示；另保留 Xcode 的啟動測試。

自動柱辨識另有靠牆柱／角柱／獨立柱分類、誤判排除、部分輪廓與確認／刪除保存測試。傾角測試涵蓋已知斜牆、斜地坪、缺地坪／跨度不足、雜訊及家具遮擋排除；介面測試涵蓋公分偏移、方向示意、快速換牆、缺測、放大字體、旋轉與報告分享。

在 Xcode 選擇可用模擬器後，使用 **Product → Test**。記憶體較小的 Mac 可關閉平行測試，使用單台模擬器依序執行。

Debug 版本可在 scheme 的 **Arguments Passed On Launch** 加入：

```text
--roomplan-preview
```

此參數以固定的範例幾何直接開啟結果頁，供版面與輸出測試使用。預覽提供兩份 DXF 匯出；因沒有真實的 `CapturedRoom`，完整 ZIP 選項會停用，不會冒充實際的 RoomPlan 結果。PDF／PNG 產生流程仍由單元測試驗證。重新開啟測試另外使用 `--saved-file-fixture`，詳見開啟舊檔說明。

也可單獨使用 `--automatic-columns-preview` 查看自動柱辨識，或 `--wall-inclination-preview` 查看傾角圖解。兩者均為明示「非實測」的合成資料，不能作為現場辨識或量測精度的證明。

功能測試使用模擬器與固定資料；實際辨識、USDZ 內容、長時間掃描、兩種模式的相機切換及量測誤差仍需在 LiDAR 實機驗證。

## 目前限制與後續方向

- 以單一房間與直線構件為主；曲面在平面圖以直線近似，並顯示提示。
- 平面圖線條粗細用於區分類別，不代表量測到的牆厚；門的開啟方向未標示。
- 尚無牆、門窗位置與尺寸的手動編輯，也沒有多房間／多樓層合併。
- 尚無專案列表與自動儲存，離開結果頁前請先匯出；已儲存檔案可從首頁重新開啟檢視，尚未支援接續原本的掃描 Session。
- 尺寸與 QA 指標為掃描估計及操作提示，沒有經過精度校正或與 Polycam 的對照測試。

後續優先方向為專案保存、平面圖修正與註記，以及 SVG 匯出。這些為規劃項目，尚未實作。

## 程式架構

| 檔案 | 職責 |
| --- | --- |
| `ScanModeViewController.swift` | 模式首頁、硬體支援與相機權限 |
| `RoomPlanScanViewController.swift` | 獨立 RoomPlan 掃描與結果導覽 |
| `RoomPlanResultViewController.swift` | 3D、平面圖、構件清單與分享 |
| `FloorPlanDocument.swift` | 構件資料、編號與公尺座標投影 |
| `FloorPlanRenderer.swift` | 畫面／PDF／PNG 共用繪圖與構件選取 |
| `RoomPlanExportManager.swift` | RoomPlan 模型、資料、平面圖與 ZIP 輸出 |
| `RoomPlanCADExporter.swift` | 毫米制 3D／2D DXF、構件分層、門窗洞口與座標轉換 |
| `RoomPlanWallGeometry.swift` | 立面與 CAD 共用的門窗父牆／共平面關係 |
| `AutomaticColumnDetector.swift`、`ColumnMeshSection.swift` | 自動柱候選、Mesh 快照與高低水平斷面 |
| `RoomColumn.swift`、`ColumnEditorViewController.swift` | 柱資料、部分輪廓、距離及檢查／修正／確認 |
| `WallInclinationAnalyzer.swift`、`WallInclinationReport.swift` | Mesh 平面擬合、重力偏垂、地坪參考與量測品質 |
| `WallInclinationViewController.swift`、`WallInclinationVisualViews.swift` | 公分偏移、側視圖、平面圖方向及詳細資料 |
| `WallInclinationExporter.swift` | 傾角 PDF／CSV／JSON 報告 |
| `WallElevationDocument.swift` | 前後左右四向投影、牆面合併、門窗位置與統一高度基準 |
| `WallElevationRenderer.swift`、`WallElevationView.swift` | 立面繪圖、尺寸、點選、縮放與四方向切換 |
| `ScanFileImporter.swift` | 首頁檔案讀取、ZIP 辨識、暫存副本與生命週期 |
| `ScanGeometryReader.swift` | 點雲／Mesh PLY 與舊版 JSON 驗證及讀取 |
| `SavedCADDocument.swift` | 本 App DXF 的線段、面片、文字及毫米轉換 |
| `SavedScanViewController.swift` | 已存點雲、Mesh、CAD 與 USDZ 的獨立檢視 |
| `ViewController.swift` | 點雲掃描、檢視、量測與輸出協調 |
| `LiDARScanner.swift` | 深度與相機顏色轉換為世界座標點雲 |
| `MeshDataManager.swift` | Mesh 保存、幾何檢查與 PLY 輸出 |
| `ScanBundleManager.swift` | 點雲／Mesh／Metadata 資料包 |

## 授權與第三方元件

本專案目前尚未指定開源授權。第三方元件依其各自授權使用，請見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。Apple 系統框架隨 Apple SDK 提供，不包含於本儲存庫內。
