# 书集 App 架构设计与 ERD 文档（当前实现版）

> 更新日期：2026-12-24
> 对应代码版本：`1.24.0+46`
> 说明：当前系统为**纯客户端 Flutter App + 可选云端 AI + GitHub 图床 + 闲管家开放平台**，无自建服务端。本文档按当前代码（`apps/mobile/lib`）重写，替代早期 v2.0 设计文档中的过时流程/字段说明。

## 1. 架构总览

```mermaid
flowchart TB
  UI[Flutter UI<br/>features/*] --> CTL[AppController<br/>core/data/app_controller.dart]
  CTL --> DOM[领域策略<br/>domain/*]
  CTL --> IMG[图像处理<br/>imaging/image_processor.dart<br/>imaging/vision_prep.dart]
  CTL --> OCR[OCR/条码<br/>ocr/*]
  CTL --> NET[网络客户端<br/>network/*]
  CTL --> DATA[本地存储<br/>data/local_store.dart]
  CTL --> PLAT[平台能力<br/>platform/*]
  IMG --> ISO[Dart Isolate]
  NET --> AI[OpenAI 兼容大模型<br/>视觉/文本]
  NET --> XY[闲管家开放平台<br/>open.goofish.pro]
  NET --> GH[GitHub Contents API]
  NET --> CDN[jsDelivr 多镜像 CDN]
  NET --> BOOK[公开图书数据源<br/>豆瓣/360/Google Books/OpenLibrary]
  OCR --> MLKIT[Google ML Kit]
  UI --> PROV[provider 状态管理]
```

核心原则：

1. **AI 只做判断，不直接改图**：视觉模型输出严格 JSON（旋转角度、裁剪框、分组编号、册数、套装信息、描述），本地代码校验后确定性执行；任何异常回退本地规则。
2. **纯客户端**：设置与任务保存在手机本地 JSON；无自建服务器、无云数据库。
3. **图片公网化**：商品图上传 GitHub 仓库 `tasks/`；客户端探测多个 CDN 镜像并确认可访问后，把可用 URL 交给闲管家。
4. **正式发布**：发品流程固定为“创建商品 → 上架 → 轮询销售中（product_status=22）→ 清理本次 GitHub 图片”，不再执行自动下架。

## 2. 技术选型

| 类别 | 选型 |
| --- | --- |
| 框架 | Flutter / Dart 3（`sdk: ^3.13.7`） |
| 状态管理 | `provider`（ChangeNotifier） |
| 网络 | `http` |
| 图像处理 | `image` 4.3.0（纯 Dart，Isolate 后台执行） |
| 系统选图 | `image_picker`（多选相册） |
| OCR/条码 | `google_mlkit_text_recognition`（中文）、`google_mlkit_barcode_scanning` |
| 其他依赖 | `path_provider`、`uuid`、`crypto`、`cupertino_icons` |
| Android 原生 | Kotlin MethodChannel：前台保活服务、MediaStore 保存图片、打开 URL |
| 代码仓库 | GitHub `wolfjin/xianyu-book-images` → `book-collection/`（图片目录为 `tasks/`） |

## 3. 分层与模块职责

依赖方向：`features/* → core/data → core/network | core/imaging | core/ocr | core/domain | core/platform`；`core/domain` 为纯 Dart 规则，不依赖 Flutter 和网络插件。

| 文件 | 职责 |
| --- | --- |
| `lib/main.dart` | 初始化本地存储、`AppController`、ML Kit 识别器/方向检测器、处理图目录，启动 App |
| `lib/core/data/app_controller.dart` | 全流程编排：选图、处理（AI 规划/校验/回退）、ISBN、分组、套装信息/数册数/描述、发布、任务、设置、手动编辑、本地保存 |
| `lib/core/data/local_store.dart` | `KeyValueStore` 抽象、内存实现、JSON 文件实现；`LocalRepository` 读写 `settings` / `tasks` |
| `lib/core/data/photo_picker.dart` | 封装 `image_picker.pickMultiImage`，Android 反转返回顺序还原用户选择顺序 |
| `lib/core/domain/models.dart` | `SettingsModel`、`PhotoItem`、`BookSetCandidate`、`TaskRecord`、`ListingProgress` 等模型与 JSON 序列化 |
| `lib/core/domain/description_policy.dart` | 描述固定模板、校验规则、年龄格式化、重复“系列”/开头标题行清理 |
| `lib/core/domain/grouping_policy.dart` | 本地分组兜底：文件名前缀、多书合影/ISBN 边界、DP 切分、碎片合并/长组拆分、册数/标题提取 |
| `lib/core/domain/isbn.dart` | ISBN 规范化/校验/提取、`isIsbnLikeText` 疑似 ISBN 文本判断 |
| `lib/core/domain/publish_policy.dart` | 价格与发布模式策略（历史兼容；当前流程固定正式发布） |
| `lib/core/imaging/image_processor.dart` | `ProcessedImage`、`ImageProcessor`、`ManualImageEditor`、`PlannedImageProcessor`、`NormalizedCrop`；解码/EXIF/旋转/裁剪/提亮/JPEG；本地多书合影与册数提示 |
| `lib/core/imaging/vision_prep.dart` | 视觉模型图片准备：压缩、坐标网格、联系表拼接（分组/套装信息） |
| `lib/core/ocr/isbn_recognizer.dart` | ML Kit 条码 + OCR；返回有效 ISBN、ocrText、isIsbnLike |
| `lib/core/ocr/orientation_detector.dart` | 本地方向检测兜底（ML Kit 行 angle / 四方向评分 + 缩略图） |
| `lib/core/network/vision_planner.dart` | 视觉模型客户端：`planPhoto`（旋转+裁剪）、`verifyUpright`（方向校验）、`groupPhotos`（联系表分组） |
| `lib/core/network/ai_set_info.dart` | AI 套装信息与描述：独立数册数调用 + 标题/作者/出版社/ISBN/适龄/描述生成 |
| `lib/core/network/ai_description.dart` | 旧版纯文本描述优化器（保留用于测试/兼容注入） |
| `lib/core/network/ai_grouping.dart` | 旧版文本分组优化器（手动 `groupWithAi` 兼容） |
| `lib/core/network/ai_count.dart` | 文本册数估计（视觉数册数不可用时的旧兜底） |
| `lib/core/network/isbn_lookup.dart` | 公开 ISBN 查询（豆瓣/360/Google Books/Open Library）+ OpenAI 兼容文本查询 |
| `lib/core/network/image_host.dart` | `ImageHosting` 接口；`GitHubImageHost` 上传/删除/连接测试/多 CDN 镜像探测预热 |
| `lib/core/network/xianyu_client.dart` | 闲管家客户端：MD5 签名、授权店铺、产品创建/编辑/发布/下架/详情、payload 构造 |
| `lib/core/network/ai_connection.dart` | 大模型连通性测试（最小 chat/completions 请求） |
| `lib/core/platform/keep_alive.dart` | `book_collection/keep_alive` MethodChannel：启动/更新/停止前台保活服务、openUrl |
| `lib/core/platform/image_saver.dart` | `ImageSaver` 接口与 `MethodChannelImageSaver`（`book_collection/media_store`） |
| `lib/features/home/` | 首页：入口、步骤说明、定价/模式展示 |
| `lib/features/picker/` | 选图页：相册网格、多选/全选、底部托盘、长按标记套装起始图 |
| `lib/features/processing/` | 处理进度页：4 大步进度、当前处理图、取消 |
| `lib/features/review/` | 确认套装页：套装卡片（不展示描述）、勾选/全选、编辑套装页、图库入口 |
| `lib/features/publish/`、`done/` | 发布进度与完成页 |
| `lib/features/tasks/` | 任务列表：恢复、删除、继续发布 |
| `lib/features/settings/` | 设置页：闲管家/GitHub/大模型配置与连接测试、隐私说明 |
| `lib/features/common/photo_gallery.dart` | 图库大图：左右滑动、原图/处理后切换、添加图片/手动编辑/保存整套（处理后或原图）/从套装移除 |
| `lib/features/common/photo_edit_page.dart` | 手动编辑：旋转 90°、四角/四边拖动裁剪、提亮滑块、保存修改 |
| `lib/core/ui/` | 颜色、文本、卡片、按钮、封面、胶囊等设计系统组件 |
| `lib/core/platform/platform_actions.dart` | 平台动作封装（如打开 URL） |

## 4. 核心流程

### 4.1 选图 → 处理 → 分组 → 套装信息

```mermaid
sequenceDiagram
  participant U as 用户
  participant UI as Picker/Processing
  participant C as AppController
  participant VP as VisionPlanner
  participant P as DartImageProcessor
  participant OCR as ML Kit
  participant EN as SetInfoEnricher

  U->>UI: 相册多选
  UI->>C: openPicker()
  C->>C: availablePhotos/selectedIds 更新（默认全选）
  U->>UI: 开始整理
  C->>UI: 显示处理进度（步骤 0/4）
  loop 每张照片
    C->>VP: planPhoto(原图字节)
    VP-->>C: {rotation, crop[]}（校验后）
    C->>P: processPlanned(rotation, crop)
    P-->>C: 处理后 JPEG
    C->>VP: verifyUpright(处理后图)
    VP-->>C: correction（0/90/180/270）
    opt correction != 0（最多 2 次）
      C->>P: 调整旋转后重新处理（仍用原图+原裁剪框）
      P-->>C: 最终 JPEG
    end
    Note over C,VP: 未配置模型/请求失败/返回不合法 → 回退本地方向检测 + 自动裁边；<br/>连续 2 张规划失败则本批次停用视觉规划
  end
  C->>OCR: 逐张 ISBN/条码+OCR
  OCR-->>C: isbn/ocrText/isIsbnLike
  C->>VP: groupPhotos(处理图联系表)
  VP-->>C: 分组索引（校验覆盖率；失败回退本地分组）
  C->>C: 构建 BookSetCandidate 草稿
  loop 每套
    C->>EN: enrich（内部先独立 AI 数册数，再生成套装信息/描述）
    EN-->>C: bookCount/title/author/publisher/isbn/ageRange/description
    C->>C: 校验描述，必要时按模板重建；更新候选
  end
  C->>C: 自动保存草稿任务
```

关键实现细节：

- **图片准备**：`prepareVisionJpeg` 先烘焙 EXIF，缩放到最长边（规划 768px / 校验 640px），JPEG 质量 75；规划图叠加 10% 红色坐标网格与 100..900 标签。
- **裁剪坐标**：模型返回的 `crop` 基于旋转前原图；`_transformCropToRotated` 将 `[x1,y1,x2,y2]` 转换到旋转后坐标（90/180/270），再映射像素裁剪（至少 1px，保证合法）。
- **方向校验**：模型 `correction` 累加到旋转角度后重新处理原图（裁剪框仍基于原图，等价于结果再旋转）；`_verifyRotation` 异常时保留当前结果。
- **失败回退**：`processSelected` 中 `visionDisabled` 由连续两次 `planPhoto` 失败触发；`verifyUpright` 失败不导致图片失败；`groupPhotos` 失败/索引非法回退 `PhotoGroupingPolicy.group`。
- **本地处理**：`_processImageSync` 始终在 Isolate 中执行解码、旋转、裁剪、`_applyGammaInPlace`（默认 gamma 1.03）、JPEG 95；原逻辑还计算 `_countBooksHint` 与 `_detectMultiBookBox`。
- **AI 套装信息**：
  - `OpenAiCompatibleSetInfoEnricher.enrich` 先构建大尺寸联系表（≤2 张 1 列/560px；≤4 张 2 列/480px；≤9 张 3 列/420px；更多 4 列/360px）；
  - 第一轮调用逐字提示数“不同书本”返回 `bookCount`（1~200 校验）；
  - 第二轮把 `bookCount` 作为实际册数提示，结合 OCR/ISBN/当前信息生成套装信息和描述；第二轮失败但已得到 `bookCount` 时仍返回 `bookCount` 结果；
  - 控制器 `_applySetInfo` 更新标题/作者/出版社/ISBN/适龄/册数/描述：仅当现有 ISBN 无效或来源非 `LOCAL` 时采用 AI ISBN（标记 `AI_VISION`）；描述规范化并校验，不合规回退模板。
- **进度阶段**（`processStep` 0~3）：图片处理 → 获取 ISBN 码 → 按套装分组 → 生成套装信息与描述。
- **取消**：每个循环/请求前后检查 `_cancelRequested`，取消后清空本次处理状态并停止前台保活。

### 4.2 发布到闲鱼（闲管家）

```mermaid
sequenceDiagram
  participant U as 用户
  participant C as AppController
  participant GH as GitHubImageHost
  participant CDN as 多 CDN 镜像
  participant XY as 闲管家 API

  U->>C: 点击发布到闲鱼（勾选套装）
  C->>C: 解析 targets / 校验 ISBN 与描述 / 过滤 ISBN 图和最多 9 图
  loop 每套
    loop 每张图
      C->>GH: PUT /repos/{repo}/contents/tasks/{name}.jpg
      GH-->>C: commit sha + jsDelivr 主 URL
      C->>GH: waitUntilAvailable(url)
      GH->>CDN: 依次 GET 候选镜像（可重试）
      CDN-->>GH: 第一个 2xx 图片 URL
      GH-->>C: 可用镜像 URL
    end
    C->>XY: product/create（payload，title+content 独立字段）
    XY-->>C: 数字 product_id
    C->>XY: product/publish（product_id 数字类型）
    loop 最多 75 次，间隔 800ms
      C->>XY: product/detail
      XY-->>C: product_status
    end
    alt product_status == 22
      C->>GH: 删除本次上传的 GitHub 图片
    else 超时/错误
      C->>C: 标记失败（商品已创建时不删图，便于重试）
    end
  end
  C->>C: 保存任务记录（成功集合/状态）
```

发布要点：

- **目标筛选**：`sets.where((s) => selectedSetIds.isEmpty || selectedSetIds.contains(s.id))`；已完成套装默认跳过（除非重新选择）；失败/未完成可重试。
- **图片过滤与上限**：先过滤 `isIsbnMarker` 与 `isIsbnLikeText`；非 ISBN 列表为空时退回全部图片；`.take(9)`。
- **CDN 候选顺序**：`jsd.onmicrosoft.cn` → `fastly.jsdelivr.net` → `gcore.jsdelivr.net` → `jsdelivr.b-cdn.net` → `cdn.jsdelivr.net` → `cdn.jsdmirror.com`；`_preferredCdnHost` 记住本批次成功的主机后续优先；每个镜像 GET 结果必须 2xx 且非 HTML/JSON；404/408/429/5xx 作为可重试候选，网络错误/超时直接尝试下一个镜像；全部失败抛 `IMAGE_HOST_ERROR`。
- **轮询**：`pollInterval` 默认 800ms，`maxPolls` 默认 75；`_pollDetail` 捕获单次异常并继续重试，超时判定失败。
- **清理**：成功（22）后 `_cleanupUploadedImages` 分批并发 4 个调用 `deleteByUrl`，单张失败吞掉不影响发布结果；创建前失败删除已上传图；商品已创建但发布失败保留图片。
- **请求体**：`title` 与 `content` 独立；`content` 经过 `DescriptionPolicy.stripLeadingTitleLine` 处理，不额外拼标题；`publish_shop[0]` 字段见 §6.1。

### 4.3 手动编辑与本地保存

- 图库页传入 `setId` 时从 `AppController.sets` 读取实时照片，不持有过期快照。
- 手动编辑页维护本地 `rotationDelta`、归一化 `crop Rect`、`gamma`；预览用 `RotatedBox` + `ColorFiltered` 近似展示；保存调用 `controller.editPhoto`：
  - 读取当前处理图（`processedBytes` 或 `processedPath`/`path`）；
  - `ManualImageEditor.editImage` 在 Isolate 中追加旋转、裁剪、gamma、JPEG 95；
  - 写入新文件 `<photoId>_edit_<micros>.jpg`（或内存字节），更新 `sets`、`previews`，减少 `_completedSetIds`，触发 `_autosaveEdited()`。
- 从套装移除：`removePhotoFromSet` 至少保留 1 张，否则返回错误。
- 添加图片：`addPhotosToSet(setId)` 调用 `PhotoPicker.pickPhotos()` 从手机相册选择，逐张按与主流程相同的方式处理（可选 AI 旋转/裁剪+方向校验，回退本地旋转/裁剪/提亮），写入处理文件后追加到套装 `photos` 并自动保存任务。
- 保存整套：`saveSetImagesToLocal(setId, original: false)` 过滤疑似 ISBN 图；默认逐张读取处理图字节（保持原始像素分辨率），`original: true` 直接读取原图字节（不重新压缩），调用 `ImageSaver.saveImage`；Android 端保存到 `Pictures/书集`（MediaStore Q+；旧版写公共 Pictures 并 MediaScanner，需要 WRITE_EXTERNAL_STORAGE）。返回 `SaveImagesResult{saved, location, error}`。
- 图片清晰度：处理/手动编辑均不缩放像素尺寸，JPEG 编码质量 `98`（`JpegChroma.yuv444`）；看图页使用 `FilterQuality.high` 渲染并标注分辨率，保存原图时字节原样写入。

## 5. 数据模型与 ERD

### 5.1 领域模型（`lib/core/domain/models.dart`）

```mermaid
erDiagram
  TASK_RECORD ||--o{ BOOK_SET_CANDIDATE : contains
  BOOK_SET_CANDIDATE ||--o{ PHOTO_ITEM : photos
  SETTINGS_MODEL ||--|| APP : configures

  SETTINGS_MODEL {
    bool autoPublishToXianyu "历史兼容字段"
    int defaultPriceCents "默认 10000"
    string categoryName "童书育儿"
    string xianyuAppKey
    string xianyuAppSecret
    string xianyuShopUserName
    string xianyuShopName
    string githubToken
    string githubRepo "默认 wolfjin/xianyu-book-images"
    string githubBranch "默认 main"
    string aiBaseUrl
    string aiApiKey
    string aiModel
  }

  PHOTO_ITEM {
    string id
    string name
    string path
    bytes bytes "可选原图字节"
    bytes processedBytes "内存模式处理图"
    string processedPath "文件模式处理图"
    int width
    int height
    int rotationDeg
    string isbn
    string ocrText
    bool isIsbnPage
    bool multiBookHint
    int bookCountHint
    bool isSetStart
  }

  BOOK_SET_CANDIDATE {
    string id
    string title
    string isbn
    int actualCount
    string author
    string publisher
    string description
    bool isbnPending
    string isbnSource "LOCAL/AI_LOOKUP/EXTERNAL_LOOKUP/AI_VISION"
    string ageRange "如 3-9，可为空"
    list photos
  }

  TASK_RECORD {
    string id
    string title
    int photoCount
    int setCount
    string publishMode "历史兼容枚举"
    string statusText
    datetime createdAt
    bool success
    bool isDraft
    list sets
    list succeededSetIds
  }
```

说明：

- `PhotoItem` 的 `processedBytes` / `processedPath` 二选一使用：真机默认 `processedDir` 非空，处理图写文件；测试/内存模式写 `processedBytes`。
- `BookSetCandidate.copyWith` 不允许把非空字段改回 null；`isbnSource` 为空时保持原值。
- `TaskRecord.publishMode` 仍按 `PublishMode.apiValue` 序列化（`GOOFISH_ONLY` / `XIANYU_PUBLISH_THEN_DOWN`），仅用于兼容历史任务；当前发品流程固定正式发布，结果状态不依赖该字段。
- `ListingProgress` 为发布页行状态（pending/saving/saved/publishing/onSale/downShelving/downShelved/failed），当前流程使用 pending → saving → publishing → onSale/failed（history 中仍保留下架枚举以兼容旧数据/组件）。

### 5.2 本地持久化 JSON

文件位置：应用文档目录 `book_collection_store.json`（`JsonFileKeyValueStore`）。

```json
{
  "settings": {
    "autoPublishToXianyu": false,
    "defaultPriceCents": 10000,
    "categoryName": "童书育儿",
    "xianyuAppKey": "",
    "xianyuAppSecret": "",
    "xianyuShopUserName": "",
    "xianyuShopName": "",
    "githubToken": "",
    "githubRepo": "wolfjin/xianyu-book-images",
    "githubBranch": "main",
    "aiBaseUrl": "",
    "aiApiKey": "",
    "aiModel": ""
  },
  "tasks": [
    {
      "id": "local-1797843980123",
      "title": "5 个套装 · 31 张照片",
      "photoCount": 31,
      "setCount": 5,
      "publishMode": "XIANYU_PUBLISH_THEN_DOWN",
      "statusText": "处理完成 · 可继续编辑发布",
      "createdAt": "2026-12-21T09:00:00.000Z",
      "success": false,
      "isDraft": true,
      "succeededSetIds": [],
      "sets": [
        {
          "id": "set-1",
          "title": "小屁孩日记",
          "isbn": "9787540543976",
          "actualCount": 11,
          "author": "[美]杰夫·金尼",
          "publisher": "新世纪出版社",
          "description": "小屁孩日记系列共11本，新世纪出版社正版，[美]杰夫·金尼经典作品，适合8-14岁小朋友阅读。\n插图精美，故事生动有趣，亲子共读很合适。内页干净，无涂画破损，保存很好。\n\n非偏远地区包邮，支持北京自提，售出不退，喜欢直接拍，细节图可发～",
          "isbnPending": false,
          "isbnSource": "AI_LOOKUP",
          "ageRange": "8-14",
          "photos": [
            {
              "id": "uuid",
              "name": "IMG_001.jpg",
              "path": "/.../cache/IMG_001.jpg",
              "processedPath": "/.../book_collection_processed/<id>_<ts>.jpg",
              "width": 1080,
              "height": 1440,
              "rotationDeg": 270,
              "ocrText": "...",
              "isIsbnPage": false,
              "multiBookHint": false,
              "bookCountHint": 11,
              "isSetStart": false
            }
          ]
        }
      ]
    }
  ]
}
```

- 处理图文件目录：应用文档目录 `book_collection_processed/`，文件名 `<photoId>_<micros>.jpg`、`<photoId>_r<rotation>.jpg`、`<photoId>_edit_<micros>.jpg`。
- 保存整套输出目录（系统相册）：`Pictures/书集/`；处理后为 `<setTitle>_<index>.jpg`，原图为 `<setTitle>_原图_<index>.<ext>`（Android MediaStore 保存，显示名可能自动重命名）。
- 本地保存设置/任务均通过 `LocalRepository`，`saveCurrentTask`/`_autosaveEdited` 串行化写入（`_saveChain`）。

### 5.3 发布阶段与统计

- `PendingPublishCount` = 当前未完成套装数；`selectedSetIds` 初始为全部套装，恢复任务默认勾选未完成套装。
- 发布成功集合 `_completedSetIds` 存入 `TaskRecord.succeededSetIds`；再次发布只发未完成（或用户重新勾选）。
- 任务可删除：`deleteTask(id)` 更新 `tasks` 与本地存储。

## 6. 外部接口契约

### 6.1 闲管家开放平台

- 基地址：`https://open.goofish.pro`
- 签名与通用请求（`XianyuDirectClient._call`）：
  - `bodyString = jsonEncode(body)`（紧凑 UTF-8 JSON）；
  - `timestamp = 当前 Unix 秒`；
  - `sign = md5('$appKey,${md5(bodyString)},$timestamp,$appSecret')`；
  - `POST {baseUrl}{path}?appid={appKey}&timestamp={ts}&sign={sign}`，Header `Content-Type: application/json`；
  - 成功判定：HTTP 2xx 且响应 `code` 为 `0`/`200`（字符串或数字）。
- 接口列表：

| 路径 | 方法 | 用途 | 请求/响应要点 |
| --- | --- | --- | --- |
| `/api/open/user/authorize/list` | `listAuthorizedShops` | 查询授权店铺 | 读取 `data.list[].user_name/shop_name/user_nick/authorize_id` |
| `/api/open/product/create` | `createProduct` | 创建商品 | 返回 `data.product_id`（数字，客户端转字符串保存） |
| `/api/open/product/edit` | `editProduct` | 编辑商品（客户端保留接口） | body 同 create + `product_id` |
| `/api/open/product/publish` | `publishProduct` | 上架到闲鱼 | `{product_id: 数字, user_name: [shopUserName]}` |
| `/api/open/product/downShelf` | `downShelfProduct` | 下架（保留接口/历史兼容） | `{product_id: 数字}` |
| `/api/open/product/detail` | `getProductDetail` | 查询商品详情 | `{product_id: 数字}`；读取 `product_status` / `publish_status` / `publish_shop[0].item_id` |
| `/api/open/product/list` | 仅调试/运维使用 | 商品列表 | 当前 App 无调用 |

- **`product_id` 强类型**：接口返回数字（如 `1890577888249157`）；`publish`/`detail`/`downShelf` 中必须传数字，客户端用 `int.tryParse` 转回数字，不能传字符串（否则报 `type mismatch for field "product_id"`）。
- **`product/create` 请求体**（`buildXianyuCreatePayload`）：
  ```json
  {
    "item_biz_type": 2,
    "sp_biz_type": 24,
    "channel_cat_id": "4c49139fe1b6ae4aac899d2620c5df2b",
    "channel_pv": [
      {"property_id":"3b9f06b2bccead76","property_name":"成色","value_id":"4f858720106d90f05c48684c884f5b6f","value_name":"全新"},
      {"property_id":"366a49301a9ab1bb267e0a01017d9f44","property_name":"国家/地区","value_id":"509111415a582104f70fc03831e29615","value_name":"中国大陆"},
      {"property_id":"c50e3ee049af0870","property_name":"适用年龄","value_id":"8a72a2fc1cd242c47b66b819840ea3eb","value_name":"3-6周岁"}
    ],
    "price": 10000,
    "original_price": 10000,
    "express_fee": 0,
    "stock": 1,
    "stuff_status": 100,
    "publish_shop": [{
      "images": ["https://<cdn-mirror>/gh/wolfjin/xianyu-book-images@<sha>/tasks/<file>.jpg"],
      "user_name": "<shopUserName>",
      "province": 110000, "city": 110100, "district": 110101,
      "title": "<套装标题>",
      "content": "<商品描述（不含额外标题行）>",
      "service_support": ""
    }],
    "book_data": {
      "title": "<套装标题>",
      "author": "<作者>",
      "publisher": "<出版社>",
      "isbn": "<13位ISBN>"
    }
  }
  ```
- 已知约束：图书类目不支持 `service_support: "SDR"`，必须传空字符串；标题过长会被闲鱼截断（旧数据可见溢出文本被挪入描述），因此标题保持简短系列名。

### 6.2 GitHub 图床与多 CDN 镜像

- 上传：`PUT https://api.github.com/repos/{repo}/contents/tasks/{name}`，Headers：`Authorization: Bearer <token>`、`Accept: application/vnd.github+json`、`X-GitHub-Api-Version: 2022-11-28`；Body：`{message, content: base64(jpg), branch}`；文件名 `{millisecondsSinceEpoch}-{safeBase}.jpg`（safeBase 仅保留 `[A-Za-z0-9_-]`，空则 `image`）。
- 上传重试：超时、`ClientException`/SocketException 连接中断、HTTP 429/5xx 自动重试，默认最多 4 次（延迟 800ms×重试次数递增）；非重试 4xx 直接报错；若重试返回 422（上一次 PUT 已成功但响应丢失导致文件已存在），通过 GET contents 校验并复用该文件（URL 使用分支 ref），同时缓存 blob sha 供后续清理。
- 上传响应：`commit.sha` 作为不可变 ref，`content.sha` 缓存用于后续删除；主 URL 形式 `https://cdn.jsdelivr.net/gh/{repo}@{sha}/{path}`。
- **CDN 候选探测**（`GitHubImageHost.waitUntilAvailable`）：
  - 将 URL 中 `/gh/...` 后缀重组到 6 个镜像：
    `https://jsd.onmicrosoft.cn/`、`https://fastly.jsdelivr.net/`、`https://gcore.jsdelivr.net/`、`https://jsdelivr.b-cdn.net/`、`https://cdn.jsdelivr.net/`、`https://cdn.jsdmirror.com/`；
  - 每个候选 GET（超时 15s 默认，`_client.get().timeout`）；2xx 且 content-type 不含 html/json 即成功；
  - 404/408/429/5xx 视为“主机可达但资源未就绪”，进入延迟重试（默认 800ms × 最多 12 轮）；网络错误/超时/403 直接换下一个镜像；
  - 成功后 `_preferredCdnHost` 记住该主机，本次发布后续图片优先探测它，并把上传元数据映射到新 URL 便于删除；
  - 全部失败抛 `IMAGE_HOST_ERROR`（消息包含所有镜像不可访问）。
- 删除：`DELETE /repos/{repo}/contents/{path}`，带 `sha` 与 `branch`；若缓存无 sha 先 GET 文件信息；404 视为已删除；`deleteByUrl` 可从 jsDelivr 或镜像 URL 解析 `/gh/{repo}@ref/path`。
- 连接测试：GET repo（校验 401/404/permissions.push）→ GET branch（校验分支存在）。

### 6.3 AI 大模型（OpenAI 兼容接口）

统一约定：

- URL：`{aiBaseUrl}/chat/completions`；
- 请求头：`Authorization: Bearer <apiKey>`、`Content-Type: application/json`；
- 请求体：`model`、`temperature`（0/0.1）、`max_tokens`、`messages`；当 baseUrl/model 含 `deepseek` 时附加 `"reasoning_effort": "none"`，避免思考内容占满 token 导致 content 为空；
- 图片以 `{"type":"image_url","image_url":{"url":"data:image/jpeg;base64,..."}}` 传入；
- 文本输出解析：剥离 ``` 代码块 → `jsonDecode` → 失败时截取首 `{` 到末 `}` 再解析；所有调用有超时/重试/异常兜底。

| 调用 | 实现类/方法 | 输入 | 输出 / 校验 |
| --- | --- | --- | --- |
| 旋转+裁剪规划 | `VisionPlanner.planPhoto` | 原图压缩 768px + 网格 | `{"rotation":0/90/180/270,"crop":[x1,y1,x2,y2],"confidence":..}`；crop 归一化 0~1、宽高≥5% |
| 方向校验 | `VisionPlanner.verifyUpright` | 处理后图压缩 640px | `{"correction":0/90/180/270}` |
| 套装分组 | `VisionPlanner.groupPhotos` | 处理图联系表 `#1..#N` | `{"sets":[[1,2],[3,4]]}`；每个编号出现一次、无空组、排序 |
| 数册数 | `OpenAiCompatibleSetInfoEnricher.enrich` 第一轮 | 套装联系表 + `_countPrompt` | `{"bookCount":N,"confidence":..,"reason":".."}`；1~200 |
| 套装信息+描述 | `OpenAiCompatibleSetInfoEnricher.enrich` 第二轮 | 套装联系表 + OCR + ISBN + 当前信息 + 已校对册数 | `{"title","series","author","publisher","isbn","ageMin","ageMax","description"}`；清洗/校验后合并，描述不合规回退模板 |
| 描述优化（旧） | `ai_description.dart` | 文本化套装标题/册数/作者/出版社/OCR | 固定格式描述，仅用于旧注入路径/兼容 |
| ISBN 查找（可选） | `isbn_lookup.dart` `OpenAiCompatibleIsbnLookup` | OCR + 标题/作者/出版社 | `{"title","author","publisher","isbn"}`；ISBN 13 位校验 |
| 分组优化（旧） | `ai_grouping.dart` | 照片索引/OCR/多书标记 | `{"sets":[[index...]]}`；当前自动流程用视觉联系表分组 |
| 册数估计（旧文本兜底） | `ai_count.dart` | OCR 文本列表 | 整数；视觉数册数未启用/失败时兜底 |
| 连接测试 | `ai_connection.dart` | 最小文本 `ping` | 校验 HTTP 与 choices 非空 |

公开 ISBN 数据源（`PublicIsbnLookup`）：豆瓣 `book.douban.com/j/subject_suggest` + 书目页 → 360 搜索 `www.so.com/s` → Google Books API → Open Library Search API。

### 6.4 OCR / 方向

- ISBN：`MlKitIsbnRecognizer` 使用 ML Kit Barcode Scanning 结合 OCR 文本提取 ISBN；`IsbnRecognitionResult{isbn, ocrText, isIsbnLike}`；条码扫描到任意码即 `isIsbnLike`。
- 本地方向检测兜底：`MlKitOrientationDetector` 生成 0/90/180/270 四方向 800px 缩略图，优先用行 `angle` 计算，失败时四方向 OCR 横向评分；极端失败返回 null，处理器保持 0°。

## 7. 平台能力（Android）

- **保活服务**（`MainActivity.kt` + `KeepAliveService.kt`，MethodChannel `book_collection/keep_alive`）：
  - `start({text})`：启动前台服务（Android O+ `startForegroundService`），请求 POST_NOTIFICATIONS（T+）与忽略电池优化；
  - `update({text})`：更新通知文字并重新 `startForeground`/notify；
  - `stop`：停止服务；
  - `openUrl({url})`：外部浏览器打开链接；
  - `KeepAliveService`：通知渠道 `book_collection_processing`，`FOREGROUND_SERVICE_TYPE_DATA_SYNC`（Q+）/`SPECIAL_USE`（U+），持有 PARTIAL_WAKE_LOCK 与 WiFi HIGH_PERF 锁。
- **保存图片**（MethodChannel `book_collection/media_store`，`saveImage`）：
  - 参数 `bytes(ByteArray)`、`name`、`mime`；
  - Q+：`MediaStore.Images.Media` `RELATIVE_PATH=Pictures/书集`、`IS_PENDING` 写入；
  - Q 以下：检查 `WRITE_EXTERNAL_STORAGE`（Manifest 已声明 maxSdkVersion=28），写公共 Pictures/书集并 `MediaScannerConnection.scanFile`；
  - 返回保存位置文案（如 `Pictures/书集/文件名`）。
- Manifest 权限：INTERNET、FOREGROUND_SERVICE、FOREGROUND_SERVICE_DATA_SYNC、FOREGROUND_SERVICE_SPECIAL_USE、POST_NOTIFICATIONS、WAKE_LOCK、ACCESS_WIFI_STATE、CHANGE_WIFI_STATE、REQUEST_IGNORE_BATTERY_OPTIMIZATIONS、WRITE_EXTERNAL_STORAGE(maxSdk 28)。

## 8. 安全、隐私与可靠性

- 凭据（闲管家 AppKey/AppSecret、GitHub Token、AI API Key）仅保存在本机应用私有目录的 JSON，不写入代码/APK；建议使用 Fine-grained GitHub Token 且仅授权图床仓库 Contents 读写。
- 启用大模型后，压缩后的图片（≤768/640px）会发送到用户配置的模型服务商；未配置大模型则图片不离开本机。
- GitHub 图床仓库存放商品图（公网可见）；发品成功后删除本次上传图片，降低仓库占用（删除失败不影响发品结果）。
- 所有外部调用有超时（Xianyu 15s、GitHub 30s 上传/15s 删除/15s 探测、AI 30~45s）与清晰错误提示；大模型/OCR/公开查询失败均有回退，不阻断主流程。
- 大图处理、图像缩放/联系表生成在 Isolate 中执行，避免主线程卡顿；处理图落盘以降低内存峰值。

## 9. 测试与验证

- 测试代码：`apps/mobile/test/`（unit：`domain_test.dart`、`image_processor_test.dart`、`network_clients_test.dart`；widget：`app_flow_test.dart`；helpers：`test_app.dart`）。
- 当前验证结果：`flutter analyze` 无问题，`flutter test` 共 121 项全部通过；详见 `docs/TEST_REPORT.md`。
- 真实接口验证（开发环境）：使用 `deepseek-flash` 对 31 张样本图验证旋转校验、裁剪、5 套分组、5 套册数（4/8/9/6/3）与套装信息/描述，均通过；详见测试报告。

## 10. 关键架构决策（ADR）

| 编号 | 决策 | 说明/取舍 |
| --- | --- | --- |
| ADR-01 | 纯客户端架构 | 无自建服务器/云数据库；数据在手机本地，外部能力通过直连 API 完成 |
| ADR-02 | AI 决策 + 本地确定性执行 | 视觉模型只输出严格 JSON（旋转/裁剪/分组/册数/描述），本地校验并执行；失败回退规则，避免模型直接改图 |
| ADR-03 | 两段式旋转校验 | 首轮规划可能 180° 判反；处理后再校验方向并补转，最多 2 次 |
| ADR-04 | 双独立 AI 调用（分组/数册数/套装信息） | 分组看全部照片联系表；数册数单独提问提高准确性；套装信息+描述使用大图块联系表 + OCR/ISBN |
| ADR-05 | 发品固定正式发布 | 不再提供保存待发布/自动下架模式；发布后轮询 22，失败保留图片以便重试 |
| ADR-06 | 多 CDN 镜像探测 | 国内 `cdn.jsdelivr.net` 易 Connection reset；上传后主动 GET 多镜像、预热并选择首个可用地址，按批缓存偏好 |
| ADR-07 | GitHub 图床 + 发品后清理 | 闲管家无图片上传接口；图片上传 GitHub Contents API，成功后删除本次文件节省空间；删除失败忽略 |
| ADR-08 | 描述固定模板 + 清理规则 | 保持闲鱼格式稳定，禁止“全套/本套包含/结构化字段”；清理重复“系列”和开头单独标题行 |
| ADR-09 | 凭据本地保存 | 不上传自建服务器；APK 不含密钥；用户可在后台轮换 |
| ADR-10 | Android 前台服务保活 | WakeLock+WiFiLock+通知栏进度，降低切后台/关屏暂停；ROM 差异仍需真机验证 |
