# RoomPlan 匯出至 AutoCAD

掃描後進入 RoomPlan 結果頁，點「匯出」，選單只提供「全部打包 ZIP」、「3D 結構模型.dxf」、「2D 平面圖.dxf」。透過分享選單儲存到「檔案」或傳送至 Windows／Mac。ZIP 包含兩份 DXF，以及完整的 USDZ、JSON、PDF、PNG 資料；後四者沒有單獨的匯出選項。

存好的 ZIP 與兩份 DXF 也可從 App 首頁的「開啟舊檔」查看。ZIP 還原完整構件清單與互動平面圖；單獨 DXF 提供圖形檢視，詳見 [開啟舊檔說明](OPEN_SAVED_FILES.md)。

| 選項／檔案 | 用途與內容 |
| --- | --- |
| `3D 結構模型.dxf` | `3DFACE` 結構面片與 `LINE` 輪廓；牆保留門、窗、開口的洞口，門與窗放在獨立面片圖層，開口僅有輪廓 |
| `2D 平面圖.dxf` | Z=0 的 `LINE` 向量圖；圖上標示 `TEXT` 構件編號，旁附尺寸表。窗以雙線表示，門／開口以寬度線表示 |

## 在 AutoCAD 桌面版開啟

1. 如果收到 ZIP，先解壓縮。
2. 使用「開啟」選擇 `.dxf`，不要當作圖片或 PDF 附加。
3. 使用縮放至全圖（Zoom Extents）查看內容；3D 檔可切換至等角視角與著色檢視。
4. 圖面單位為 **毫米**：長 4 公尺的牆在 CAD 中長度為 **4000**。
5. 透過圖層管理員單獨顯示、隱藏或修改牆、門窗及標示。
6. 若需要 `.dwg`，在桌面版 AutoCAD 使用 `SAVEAS`，選擇 DWG 格式。

此匯出以桌面版 AutoCAD 為目標。AutoCAD Web 對 DXF 的編輯能力有額外限制，請先在桌面版另存為 DWG；未宣稱所有 Web／行動版或第三方 CAD 功能皆相同。

## 單位與座標

- ASCII DXF 2007（`AC1021`），`$INSUNITS=4`，1 drawing unit = 1 mm。
- RoomPlan 使用公尺與 Y 向上；CAD 使用毫米與 Z 向上，轉換為 `(X, Y, Z) = 1000 × (RoomPlan.x, -RoomPlan.z, RoomPlan.y)`。
- 2D 與 3D 保留相同水平原點與方向；2D 的 Z 統一設為 0。3D 的高程保留 RoomPlan 原點，並未假定地板恰在 Z=0，也沒有地理座標定位。
- PDF／PNG 版面的縮放與頁面留白不影響 DXF 的實際比例。

## 圖層與標示

| 圖層 | 內容 |
| --- | --- |
| `WALLS` | 牆體剩餘面片或平面線段 |
| `DOORS` | 門面片／輪廓或平面寬度線 |
| `WINDOWS` | 窗面片／輪廓或平面雙線 |
| `OPENINGS` | 開口輪廓或平面寬度線；3D 不封住開口 |
| `LABELS` | W／D／F／O 編號、2D 尺寸及單位說明 |

新匯出的 3D 牆面具有明確的淺灰色 True Color，避免直接沿用黑白線稿色。2D 與輪廓維持原有圖層色；App 讀取舊 3D DXF 時，也會用淺色材質和光照顯示。True Color 使用 [Autodesk DXF 群組碼 420](https://help.autodesk.com/cloudhelp/2024/ENU/AutoCAD-DXF/files/GUID-3F0380A5-1C15-464D-BC66-2C5F094BCFB9.htm)。

2D 圖上使用 W1、D1 等短編號，避免密集門窗的尺寸文字重疊；旁邊尺寸表每欄最多 24 個構件。例如 `W1 L=4000 H=2700` 表示 W1 牆長 4000 mm、高 2700 mm。尺寸以可編輯的普通文字呈現，尚未產生關聯式 `DIMENSION` 物件，手動修改線段後文字不會自動更新。標示使用 ASCII，避免不同電腦缺少中文字型。

## 幾何範圍與限制

- 3D 為單房間結構面片，並非封閉 `3DSOLID`、具牆厚的牆體或 AutoCAD Architecture／BIM 物件。未包含家具、地板與天花板；原生完整 RoomPlan 模型以 USDZ 保留在 ZIP 中。
- 優先使用 RoomPlan 的門窗父牆關係；缺少父牆資訊時，尋找最近的共平面牆。相鄰平行牆不會重複挖洞。無法匹配至牆的構件仍獨立輸出，請在 CAD 中核對位置。
- 門窗以在父牆平面上的矩形範圍切除，保留窗台與門楣；重疊洞口以聯集方式移除。非等高牆面使用 RoomPlan 多邊形輪廓。
- 2D 以水平投影表示所有門窗／開口，並非指定剖切高度的建築施工平面圖；未量測門扇開啟方向。
- 曲面目前仍以直線／平面近似；曲面掃描的 DXF 會附提示文字，原始資料請保留 USDZ／JSON。
- 尺寸是掃描估計值，未提供建築測量等級的精度保證。此功能只改動 RoomPlan 匯出，原本 Point Cloud 的 PLY 流程保持原有用途。

## 驗證方式

單元測試檢查輸出檔中的原生實體、毫米比例、旋轉方向、Z 高度、構件分層、洞口面積與不規則牆面。Debug 的 `--roomplan-preview` 可測試 DXF 分享流程，但資料是固定範例，不能代替實機掃描驗證。

尚需在使用者實際使用的 AutoCAD 版本開檔驗收；獨立 DXF 解析器的檢查不代表已在 AutoCAD 實測。

## 格式參考

- [Autodesk DXF 3DFACE 規格](https://help.autodesk.com/cloudhelp/2020/ENU/AutoCAD-DXF/files/GUID-747865D5-51F0-45F2-BEFE-9572DBC5B151.htm)
- [Autodesk INSUNITS 單位設定](https://help.autodesk.com/cloudhelp/2023/ENU/AutoCAD-Core/files/GUID-A58A87BB-482B-4042-A00A-EEF55A2B4FD8.htm)
- [Autodesk DXF 開啟及另存 DWG 說明](https://help.autodesk.com/view/ACADWEB/ENU/?caas=caas%2Fsfdcarticles%2Fsfdcarticles%2FUnable-to-edit-DXF-file-in-AutoCAD-Web.html)
- [Apple RoomPlan 非等高表面輪廓](https://developer.apple.com/documentation/roomplan/capturedroom/surface/polygoncorners)
