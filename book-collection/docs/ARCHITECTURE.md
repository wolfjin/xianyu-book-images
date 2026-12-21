# 书集 App 架构设计与 ERD 文档（纯客户端版）

| 项目 | 内容 |
| --- | --- |
| 版本 | v2.5 |
| 编写日期 | 2026-12-18 |
| 关联文档 | `PRD.md` v2.5、`TEST_PLAN.md`、`TEST_REPORT.md`、`prototype.html` |
| 前端技术栈 | Flutter（Dart 3），Android / iOS 一套代码 |
| 架构结论 | **纯客户端，无自建服务端、无需部署任何服务器**：本机处理图片、客户端直连闲管家开放平台、GitHub 仓库 + jsDelivr 作为商品图公网地址 |

---

## 1. 架构总览

```mermaid
flowchart LR
  subgraph App[Flutter 客户端（全部运行在手机本地）]
    UI[features/* 页面与设计系统] --> CTL[AppController 状态与流程编排]
    CTL --> DOM[core/domain 纯策略]
    CTL --> IMG[core/imaging 图像处理 Isolate]
    CTL --> OCR[core/ocr ML Kit 条码 + OCR]
    CTL --> NET[core/network 客户端直连]
    CTL --> DATA[core/data 本地 JSON 存储 + 相册选择]
  end
  NET -->|签名 HTTPS 直连| XY[闲管家开放平台 open.goofish.pro]
  XY --> XYY[闲鱼商品 21/22/31]
  NET -->|Contents API 上传| GH[GitHub 仓库 wolfjin/xianyu-book-images]
  GH -->|jsDelivr 公网 URL| XY
  NET -->|ISBN 识别失败时查找| BK[公开图书数据源 Google Books / Open Library]
```

**关键边界**
- 没有 `services/` 服务端、没有数据库服务器、没有自建 API、没有对象存储/OSS 账号要求（GitHub 图床使用已有仓库）。
- 原图与处理后图片只在手机本地处理；仅商品图上传到用户自己的 GitHub 仓库。
- 闲管家 API 请求、MD5 签名、21→22→31 状态机、轮询与失败重试全部在客户端完成。
- AppKey/AppSecret、GitHub Token 由用户在设置页填写，保存在本机应用私有存储，不硬编码进 APK。

---

## 2. 技术选型

| 能力 | 实际实现 | 说明 |
| --- | --- | --- |
| 框架/语言 | Flutter 3.x + Dart 3 | 一套代码覆盖 Android/iOS；Android 已打 APK 验证 |
| 状态管理 | `provider` + `ChangeNotifier`（`AppController`） | 轻量、离线可用；页面不直接调网络 |
| 网络 | `http` + `crypto` | 客户端直连闲管家/ GitHub/公开图书数据源，全部带超时 |
| 图像处理 | `package:image` + `Isolate.run` | EXIF + ML Kit OCR 四方向评分旋转（与早期 Python 程序同算法），失败回退启发式；背景裁边 1.5%（缩略检测）、原地 LUT gamma 1.03；原图按需读取、处理图写临时文件（防 OOM）；UI 不卡死、可取消 |
| 条码/OCR | `google_mlkit_barcode_scanning` + `google_mlkit_text_recognition` | 本地条码优先 + OCR 兜底；另用 OCR 四方向评分判定图片旋转方向 |
| 相册 | `image_picker` | 系统多选相册；返回后默认全部选中 |
| 本地存储 | `path_provider` + JSON 文件 | 设置（含密钥）与任务记录；测试用 `MemoryKeyValueStore` |
| 设计系统 | `AppTheme` / `AppColors` / `AppCard` / `BookCover` / `AppPill` / `AppSwitch` | Apple 简约风，深色适配 |

> 闲管家开放平台已核对：提供 `product/category/list`、`product/create`、`product/edit`、`product/publish`、`product/downShelf`、`product/detail` 等，**不提供图片上传接口**；`publish_shop[].images` 必须是公网可访问 URL。因此客户端通过 GitHub Contents API 上传处理后图片，再用 jsDelivr 地址提供给闲管家。

---

## 3. 分层与模块职责（实际目录）

### 3.1 依赖方向

`features/* → core/data → core/network|imaging|ocr|domain`；`core/domain` 纯 Dart，不依赖 Flutter、网络、插件。

| 层 | 文件 | 职责 |
| --- | --- | --- |
| 入口/导航 | `lib/main.dart`、`lib/app/main_shell.dart` | 构造依赖、启动即显示首页、底部 Tab（首页/任务/设置） |
| 页面 `features/*` | `home/home_page.dart`、`picker/picker_page.dart`、`processing/processing_page.dart`、`review/review_page.dart`、`publish/publish_page.dart`、`done/done_page.dart`、`tasks/tasks_page.dart`、`settings/settings_page.dart` | 仅负责渲染与事件转发；设置页负责录入闲管家与 GitHub 图床配置 |
| 编排 `core/data/app_controller.dart` | 选图→处理→ISBN→分组→直连发布→任务记录；处理取消；客户端错误提示 |
| 领域 `core/domain/*` | `models.dart`、`isbn.dart`、`description_policy.dart`、`publish_policy.dart`、`grouping_policy.dart` | ISBN/描述/价格/发布策略；分组：多书合影为套装起始边界 + ISBN 图为结束边界（兼容前缀分组），OCR 数量提取 |
| 图像 `core/imaging/image_processor.dart` | `DartImageProcessor`：解码/EXIF/旋转/边色样本裁边/原地 gamma/JPEG 95；`Isolate.run` 后台执行；附加“多书合影”连通域检测（`multiBookHint`）作为套装起始边界 |
| OCR `core/ocr/` | `isbn_recognizer.dart`（使用处理后图片；条码优先 + OCR 兜底）、`orientation_detector.dart`（App 缓存目录写 800px 缩略图，先烘焙 EXIF；优先用 ML Kit 行 `angle` 计算补角，1 次 OCR；不可用时四方向评分；失败保持 0°） |
| 网络 `core/network/*` | `xianyu_client.dart`（含 `/user/authorize/list` 自动查店铺）、`image_host.dart`、`isbn_lookup.dart`、`ai_description.dart`（优化描述）、`ai_grouping.dart`（AI 辅助分组 + 索引校验）、`api_exception.dart` |
| 本地数据 `core/data/local_store.dart`、`photo_picker.dart` | JSON 文件读写设置/任务；`DevicePhotoPicker` 封装 `image_picker` |
| 设计系统 `core/ui/*` | `app_theme.dart`、`widgets.dart`（令牌/卡片/书封/按钮/开关/胶囊） |

### 3.2 公共类放置规则

| 内容 | 放置位置 |
| --- | --- |
| 页面与交互 | `lib/features/<功能>/<页面>.dart` |
| 流程编排/状态 | `lib/core/data/app_controller.dart` |
| 领域模型/校验策略 | `lib/core/domain/`（纯 Dart） |
| 外部服务客户端（闲管家/图床/ISBN） | `lib/core/network/` |
| 图像/OCR 适配 | `lib/core/imaging/`、`lib/core/ocr/` |
| 本地存储/相册 | `lib/core/data/` |
| 公共 UI 组件 | `lib/core/ui/` |
| 历史原型脚本 | `legacy/`（只读参考，不参与构建） |

---

## 4. 核心流程

```mermaid
sequenceDiagram
  actor U as 用户
  participant App as Flutter App
  participant Img as core/imaging (Isolate)
  participant OCR as core/ocr
  participant NET as core/network
  participant GH as GitHub 仓库
  participant XY as 闲管家 API
  participant BOOK as Google Books / OpenLibrary

  U->>App: 首页点“选择本地照片” → 系统相册多选
  App-->>U: 返回选图页，默认已全部选中（可移除/清空/重新选择）
  U->>App: 开始整理
  App->>Img: 逐张后台 Isolate 处理（EXIF/旋转/裁边 1.5%/gamma 1.03）
  Img-->>App: processed JPEG 写入临时文件 + 进度更新（UI 不阻塞，可取消）
  App->>OCR: 条码优先 + OCR 兜底识别 ISBN
  OCR-->>App: ISBN / OCR 文本
  alt 本地识别失败
    App->>NET: 客户端直连公开图书数据源查找 ISBN
    NET->>BOOK: 查询候选
    BOOK-->>NET: ISBN 候选
    NET-->>App: 候选（失败则待确认/人工填写）
  end
  App->>App: 分组 + 按图实际册数 + 生成套装描述
  App-->>U: 确认页（ISBN、册数、童书育儿/全新/¥100/套、描述，可编辑）
  U->>App: 开始保存 / 开始上架并下架
  loop 每个套装（串行）
    App->>NET: GitHubImageHost 上传处理后图片
    NET->>GH: PUT /repos/{repo}/contents/tasks/{name} (base64 + branch)
    GH-->>NET: commit sha
    NET-->>App: https://cdn.jsdelivr.net/gh/{repo}@{sha}/tasks/{name}
    App->>NET: XianyuDirectClient.createProduct（含签名、price=10000、类目/PV、service_support=""、book_data.isbn）
    NET->>XY: POST /api/open/product/create
    XY-->>NET: product_id（product_status=21 待发布）
    alt 自动上架到闲鱼关闭（默认）
      App-->>U: 已保存（21 待发布，未发布闲鱼）
    else 自动上架到闲鱼打开
      App->>NET: publishProduct
      NET->>XY: POST /api/open/product/publish
      loop 轮询
        App->>NET: getProductDetail
        NET->>XY: POST /api/open/product/detail
      end
      XY-->>App: product_status=22（销售中）
      App->>NET: downShelfProduct
      NET->>XY: POST /api/open/product/downShelf
      loop 轮询
        App->>NET: getProductDetail
        NET->>XY: POST /api/open/product/detail
      end
      XY-->>App: product_status=31（手动下架）
      App-->>U: 已上架并已下架
    end
  end
  App->>App: 本地保存 TaskRecord（仅元数据，不保存图片）
  App-->>U: 完成页 + 通知文案（按模式区分）
```

**失败处理**
- 上架超时（detail 一直 21）：该套标记失败「上架超时，可重试」，任务记录部分失败。
- 下架超时（detail 一直 22）：该套标记失败「商品可能仍在售，需重试下架」，完成页显示未全部完成。
- 配置缺失：提示到设置页填写闲管家或 GitHub 图床配置。
- 网络异常：所有客户端请求有超时（普通 8–15s、上传 30s），返回明确错误，不阻塞界面。
- 处理过程：在后台 Isolate 执行，进度页可取消；取消后返回选图页且不生成套装。

---

## 5. 数据模型与 ERD（本地模型）

纯客户端版不再有服务端数据库；以下为客户端领域模型与本地持久化实体（对应 `core/domain/models.dart` 与 JSON 文件 `book_collection_store.json`）。

```mermaid
erDiagram
  SETTINGS ||--o{ TASK_RECORD : "uses config"
  TASK_RECORD ||--o{ BOOK_SET_CANDIDATE : "records summary"
  BOOK_SET_CANDIDATE ||--o{ PHOTO_ITEM : contains
  BOOK_SET_CANDIDATE ||--o{ LISTING_RUN : executes
  LISTING_RUN ||--o| XIANYU_PRODUCT : "creates via API"
  BOOK_SET_CANDIDATE ||--o| ISBN_CANDIDATE : resolves

  SETTINGS {
    boolean autoPublishToXianyu "默认false：仅保存21待发布"
    int defaultPriceCents "10000 = 100元"
    string categoryName "童书育儿"
    string xianyuAppKey "本机保存"
    string xianyuAppSecret "本机保存"
    string xianyuShopUserName "店铺账号"
    string githubToken "本机保存，Contents读写"
    string githubRepo "默认 wolfjin/xianyu-book-images"
    string githubBranch "默认 main"
  }
  TASK_RECORD {
    string id PK "local-<timestamp>"
    string title "N 个套装 · M 张照片"
    int photoCount
    int setCount
    string publishMode "GOOFISH_ONLY / XIANYU_PUBLISH_THEN_DOWN"
    string statusText "已保存... / 已全部在闲鱼下架 / 部分失败"
    datetime createdAt
    boolean success
  }
  PHOTO_ITEM {
    string id PK
    string name
    string path
    bytes bytes "原图（仅本地）"
    bytes processedBytes "处理后 JPEG（仅本地）"
    int width
    int height
    int rotationDeg
    string isbn "本地识别结果"
    string ocrText
    boolean isIsbnPage "按文件名/标记判断，不计入册数"
  }
  ISBN_CANDIDATE {
    string isbn
    string title
    string author
    string publisher
    number confidence
    string source "LOCAL / EXTERNAL_LOOKUP / MANUAL"
  }
  BOOK_SET_CANDIDATE {
    string id PK
    string title
    string isbn "13位校验"
    int actualCount "按图实际不重复册数"
    string author
    string publisher
    string description "套装口吻+固定物流段"
    int priceCents "10000"
    boolean isbnPending
    string isbnSource
  }
  LISTING_RUN {
    string setId FK
    string title
    string stage "pending/saving/saved/publishing/onSale/downShelving/downShelved/failed"
    string pillLabel
    string meta
    string error
  }
  XIANYU_PRODUCT {
    string productId PK "闲管家返回"
    int productStatus "21待发布/22销售中/31手动下架"
    int publishStatus "2初始/3上架/4下架"
    string itemId "闲鱼商品ID"
  }
```

### 5.1 本地持久化 JSON 结构

```json
{
  "settings": {
    "autoPublishToXianyu": false,
    "defaultPriceCents": 10000,
    "categoryName": "童书育儿",
    "xianyuAppKey": "",
    "xianyuAppSecret": "",
    "xianyuShopUserName": "",
    "githubToken": "",
    "githubRepo": "wolfjin/xianyu-book-images",
    "githubBranch": "main"
  },
  "tasks": [
    {
      "id": "local-1797580000000",
      "title": "5 个套装 · 24 张照片",
      "photoCount": 24,
      "setCount": 5,
      "publishMode": "GOOFISH_ONLY",
      "statusText": "已保存到闲管家（未发布到闲鱼）",
      "createdAt": "2026-12-18T09:00:00.000Z",
      "success": true
    }
  ]
}
```

> 不持久化历史照片与处理图；任务记录仅保存元数据。

### 5.2 商品状态机

```mermaid
stateDiagram-v2
  [*] --> CREATED: product/create (21 待发布)
  CREATED --> SAVED_UNPUBLISHED: 开关关闭（默认）· 仅保存
  CREATED --> PUBLISHING: 开关打开 · publish 请求
  PUBLISHING --> ON_SALE: detail.product_status=22
  PUBLISHING --> FAILED_PUBLISH: 超时/错误
  ON_SALE --> DOWN_SHELVING: downShelf 请求
  DOWN_SHELVING --> DOWN_SHELVED: detail.product_status=31
  DOWN_SHELVING --> FAILED_DOWN_SHELF: 超时/错误（仍在售，完成页告警）
  FAILED_PUBLISH --> PUBLISHING: 重试
  FAILED_DOWN_SHELF --> DOWN_SHELVING: 重试下架
  SAVED_UNPUBLISHED --> [*]
  DOWN_SHELVED --> [*]
```

---

## 6. 闲管家直连契约（客户端）

- 基地址：`https://open.goofish.pro`
- 签名（与已验证脚本一致）：
  `sign = md5(appKey + "," + md5(bodyString) + "," + timestamp + "," + appSecret)`
  - `bodyString`：请求 JSON 紧凑字符串（UTF-8）；
  - `timestamp`：秒级；
  - URL：`POST {baseUrl}{path}?appid={appKey}&timestamp={ts}&sign={sign}`；
  - `Content-Type: application/json`。
- 接口：`/api/open/product/create`、`/edit`、`/publish`、`/downShelf`、`/detail`。
- `product/create` 关键字段（客户端 `buildXianyuCreatePayload`）：
  - `item_biz_type=2`、`sp_biz_type=24`、`channel_cat_id=4c49139fe1b6ae4aac899d2620c5df2b`（童书育儿）；
  - `channel_pv`：成色=全新、国家/地区=中国大陆、适用年龄=3-6周岁；
  - `price=10000`、`original_price=10000`、`express_fee=0`、`stock=1`、`stuff_status=100`；
  - `publish_shop[0]`：`images`（jsDelivr 公网 URL 数组）、`user_name`（店铺账号）、地区 110000/110100/110101、`title`、`content`、`service_support=""`；
  - `book_data`：`title/author/publisher/isbn`。
- `product/publish`：`{product_id, user_name: [shopUserName]}`
- `product/downShelf`：`{product_id}`
- `product/detail`：`{product_id}`，读取 `product_status` / `publish_status` / `publish_shop[0].item_id`
- 不发送 `publish_status:1`（已验证无效）；闲管家无闲鱼草稿箱。
- 默认模式 `GOOFISH_ONLY`：只 create，停在 21 待发布，不调用 publish/downShelf；打开“自动上架到闲鱼”后才执行每套独立 `22→31` 闭环。

---

## 7. 图片公网 URL（GitHub 图床）

- 上传：`PUT https://api.github.com/repos/{owner}/{repo}/contents/tasks/{timestamp-name}.jpg`
  - Header：`Authorization: Bearer <PAT>`、`Accept: application/vnd.github+json`、`X-GitHub-Api-Version: 2022-11-28`
  - Body：`{ message, content: base64(JPEG), branch }`
- 返回：`commit.sha`；拼接公网 URL：
  `https://cdn.jsdelivr.net/gh/{owner}/{repo}@{sha}/tasks/{timestamp-name}.jpg`
- 令牌权限：Fine-grained PAT，仅授权 `wolfjin/xianyu-book-images` 仓库，权限 `Contents: Read and write`。
- 风险/限制：仓库为公开仓库（商品图本身公网可见，符合闲鱼抓取需要）；国内手机访问 GitHub API 可能不稳定，失败会提示并可重试；凭据仅存本机，泄露后可在 GitHub/闲管家后台轮换。

---

## 8. 未来代码目录结构（当前纯客户端仓库）

```text
book-collection/
├── apps/
│   └── mobile/                          # Flutter App（Dart 3）
│       ├── lib/
│       │   ├── main.dart                # 启动：只读本地数据后立即 runApp
│       │   ├── app/main_shell.dart      # 底部 Tab（首页/任务/设置）
│       │   ├── core/
│       │   │   ├── domain/              # models / isbn / description_policy / publish_policy / grouping_policy
│       │   │   ├── data/                # app_controller / local_store / photo_picker
│       │   │   ├── imaging/image_processor.dart   # 后台 Isolate 图像处理
│       │   │   ├── ocr/isbn_recognizer.dart       # ML Kit 条码 + OCR
│       │   │   ├── network/
│       │   │   │   ├── xianyu_client.dart # 闲管家 MD5 签名与 API
│       │   │   │   ├── image_host.dart    # GitHub 图床 → jsDelivr
│       │   │   │   ├── isbn_lookup.dart   # Google Books / Open Library
│       │   │   │   └── api_exception.dart
│       │   │   └── ui/                    # app_theme.dart + widgets.dart
│       │   └── features/
│       │       ├── home/home_page.dart
│       │       ├── picker/picker_page.dart
│       │       ├── processing/processing_page.dart
│       │       ├── review/review_page.dart
│       │       ├── publish/publish_page.dart
│       │       ├── done/done_page.dart
│       │       ├── tasks/tasks_page.dart
│       │       └── settings/settings_page.dart
│       ├── android/                     # Android 壳（权限、自定义图标）
│       ├── ios/                         # iOS 壳（相册权限、AppIcon）
│       ├── test/
│       │   ├── helpers/test_app.dart
│       │   ├── unit/{domain,image_processor,network_clients}_test.dart
│       │   └── widget/app_flow_test.dart
│       └── pubspec.yaml
├── docs/
│   ├── PRD.md
│   ├── ARCHITECTURE.md                  # 本文件（含 ERD）
│   ├── TEST_PLAN.md
│   ├── TEST_REPORT.md
│   └── prototype.html
└── legacy/                              # 早期 Python / CDP 原型（只读参考）
    ├── python/process.py
    ├── python/isbn_pipeline.py
    └── cdp/xianyu_book_draft.mjs
```

> 不再包含 `services/` 与 `packages/` 服务端代码；若未来需要多设备同步或云端图床，可在客户端之外单独演进，不影响当前纯客户端链路。

---

## 9. 安全、隐私与可靠性

- **密钥**：AppKey/AppSecret/GitHub Token 不在 APK 中硬编码；用户手动填写，保存在应用私有目录 JSON；不上传任何自建服务器。后续可替换为系统安全存储/Keystore 插件。
- **隐私**：原图、处理后图片只存在手机本机；只有商品图上传到用户自己的 GitHub 仓库成为公网图；日志/提示不打印密钥。
- **图片托管**：GitHub 仓库公开可见；jsDelivr 仅代理读取；PAT 仅授予单仓库 Contents 读写权限。
- **可靠性**：客户端网络请求带超时与错误提示；处理在 Isolate 中执行、支持取消；每套商品独立执行“保存或上架→下架”闭环，下架超时会告警并阻止显示全部完成。
- **限制**：App 被杀后客户端轮询会中断（无服务端 worker）；这是纯客户端方案对个人低速使用的取舍。

---

## 10. 测试与验证

- 自动化测试：`apps/mobile/test` 下 53 条单元/Widget 测试，`flutter test` 全部通过；`flutter analyze` 无问题。
- 覆盖重点：选图自动全选/托盘、后台 Isolate 图像处理/边色样本裁边/旋转/提亮、ISBN 校验与外部查找回退、顺序分组（6 张→1 套/ISBN 切分多套）/册数/OCR 数量提取、描述规则、闲管家客户端签名与请求体、GitHub 图床上传、客户端发布流程（关闭仅 21、打开 22→31、下架失败告警）、处理取消、设置页凭据编辑、任务记录无照片。
- 详细结果与未验证项（真机 ML Kit、真实闲管家/闲鱼冒烟、性能等）见 `TEST_REPORT.md`；测试方案见 `TEST_PLAN.md`。

---

## 11. 关键决策记录（ADR）

| 编号 | 决策 | 理由 |
| --- | --- | --- |
| ADR-01 | 纯客户端架构，移除自建服务端 | 个人自用无需运维服务器；闲管家 API 可由客户端直连；避免不可达地址问题 |
| ADR-02 | 商品图上传 GitHub 仓库 + jsDelivr 公网 URL | 闲管家不支持图片上传且要求公网 URL；复用已有免费仓库，零服务端部署 |
| ADR-03 | AppKey/AppSecret/GitHub Token 仅存手机本地 | 不硬编码 APK、不经过服务器；接受个人设备上的安全取舍，可随时轮换 |
| ADR-04 | 图像处理放后台 Isolate + 检测降采样 + 原地 gamma + 处理图落临时文件 | 12MP 图片纯 Dart 处理耗时/内存高，主线程会卡死、多份整图会 OOM；原图不常驻内存，UI 可取消 |
| ADR-05 | 系统相册返回后默认全选 | 系统选择器已完成多选，回到 App 不需再点一次全选，减少重复操作 |
| ADR-06 | 默认 `GOOFISH_ONLY`（只保存 21），开关打开才 22→31 逐套闭环 | 满足先测试几轮再正式上/下架，避免误发布在售商品 |
| ADR-07 | ISBN 本地条码/OCR 优先，失败再调用公开图书数据源（Google Books/Open Library） | 无需服务端；外部结果仅辅助 ISBN/元数据，不覆盖按图实际册数 |
