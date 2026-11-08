# 開發與協作

## 取得版本

開始工作前先同步遠端 `main`。以獨立分支修改，再透過 Pull Request 整合；請勿把編譯產物、Xcode 個人設定、簽署憑證或實際場地掃描資料加入版本庫。

Windows 可以閱讀與修改原始碼。涉及 UIKit、ARKit、RoomPlan、SceneKit 的變更，需在 Mac／Xcode 驗證；Windows 上能編輯並不代表 iOS 版本已成功編譯。

## 專案格式

專案使用 Xcode 同步資料夾。新增 Swift 檔案通常放入 `LiDARScanner/` 即可，避免不必要地修改 `project.pbxproj`。保留 `.gitattributes` 的 LF 換行與 `Package.resolved` 的依賴版本。

## 驗證變更

- 文件變更：檢查內容、連結與版本資訊。
- 幾何／匯出變更：執行 `LiDARScannerTests`，檢查尺寸、座標、PDF 與圖片結果。
- 畫面／導覽變更：執行功能 UI 測試，檢查 iPhone／iPad 與旋轉版面。
- 掃描／Session 變更：使用具備 LiDAR 的實機，驗證相機權限、完成、取消、重掃與模式切換。

PR 請寫明變更原因、驗證方式與仍未驗證的部分。若測試使用固定範例資料，請註明，勿描述成實際掃描測試。

## 版本管理

目前為 `0.1.0`、Build `1`，開發預覽階段。

發佈新版本時，同步更新：

1. 根目錄 `VERSION`。
2. `LiDARScanner.xcodeproj/project.pbxproj` 中各 target 的 `MARKETING_VERSION`，及需要遞增的 `CURRENT_PROJECT_VERSION`。
3. README 的版本徽章與資訊表。
4. `CHANGELOG.md` 的新增、修正、限制與驗證紀錄。

公開 Tag 使用 `v` 加版本號，例如 `v0.1.0`。預覽版本的 GitHub Release 應標示為 Pre-release；Tag／Release 建立後才可宣告已發佈。沒有 App Store／TestFlight 發佈紀錄時，請勿暗示可直接從商店安裝。

## 授權狀態

目前尚未指定本專案的開源授權；提交較大修改前請先與維護者確認整合方式。第三方套件依其原有授權使用。
