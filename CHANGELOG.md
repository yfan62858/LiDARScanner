# 更新紀錄

本檔記錄已實作變更；規劃中的項目不列為已完成功能。

## [Unreleased]

尚無新增項目。

## [0.1.0] - 2026-11-08

第一個公開準備版本，狀態為開發預覽版（Preview），Build `1`。

### 新增

- 模式首頁，分別進入 RoomPlan 房間掃描與 Point Cloud 點雲掃描。
- RoomPlan 掃描完成後的 3D 模型、2D 平面圖與構件清單。
- 牆 W、門 D、窗 F、開口 O 的編號、尺寸與平面圖點選。
- RoomPlan 的 USDZ、原始 JSON、PDF、PNG 與 ZIP 匯出。
- PDF 平面圖附分頁構件尺寸表，PNG 輸出為 2200 × 1640。
- 點雲自動／手動收點、暫停、彩色點雲、Mesh、量測與掃描品質提示。
- 點雲 PLY、Mesh PLY 與 Metadata ZIP 匯出，及舊版點雲檔案讀取。
- 幾何／匯出單元測試、主要畫面操作測試，以及 Debug 固定幾何預覽。
- README、Windows 協作說明、共用 Xcode scheme、Git 忽略與換行設定。
- 首頁顯示 App 版本與 Build，方便問題回報。

### 版本管理

- 版本號統一為 `0.1.0`，記錄於 `VERSION`、README 與 Xcode 各 target 的版本設定。
- 初始預覽版本的 Build 為 `1`；未包含 App Store 或 TestFlight 發佈。

### 已知限制

- 尚無專案自動儲存、重新開啟、格局手動修改、多房間或多樓層合併。
- 曲面平面圖採直線近似；牆厚與門開啟方向未量測標示。
- 實際 LiDAR 辨識、USDZ 結果與量測精度仍需實機驗證。

日期為本版文件整理日期；GitHub Tag／Release 以實際建立結果為準。
