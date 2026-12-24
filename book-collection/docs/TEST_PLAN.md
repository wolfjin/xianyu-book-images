# 书集 App 测试方案

> 更新日期：2026-12-24
> 适用版本：`1.23.5+45`

## 1. 测试目标

验证当前版本核心链路：

1. AI 视觉旋转/裁剪正确执行、结果方向校验与失败回退；
2. 图片处理（Isolate）与手动编辑（旋转/裁剪/提亮/移除）正确；
3. AI 分组、AI 数册数、AI 套装信息/描述解析与校验回退；
4. 闲管家请求签名/payload/数字 `product_id`/发布轮询容错；
5. GitHub 上传、删除、多 CDN 镜像探测与等待可用；
6. 任务保存/恢复/删除、设置读写、界面关键流程；
7. 本地保存整套处理图到系统相册。

## 2. 测试分层与工具

| 层级 | 路径 | 工具/说明 |
| --- | --- | --- |
| 单元测试（领域/策略） | `test/unit/domain_test.dart` | `flutter test`；Fake 依赖，覆盖控制器流程与策略 |
| 单元测试（图像） | `test/unit/image_processor_test.dart` | 使用 `image` 生成测试图，验证处理/裁剪/旋转/gamma/手册编辑 |
| 单元测试（网络客户端） | `test/unit/network_clients_test.dart` | `MockClient` 模拟 HTTP，验证请求体/签名/解析/重试/镜像切换 |
| Widget/流程测试 | `test/widget/app_flow_test.dart` | WidgetTester 驱动首页→选图→处理→确认→发布→完成/任务/设置/图库/手动编辑 |
| 测试辅助 | `test/helpers/test_app.dart` | Fake 处理器/识别器/图床/闲管家/AI/视觉规划/套装信息/存储等 |
| 真实接口验证（开发） | 临时测试/脚本 | 使用真实 `deepseek-flash` 验证 31 张样本图的规划/校验/分组/数册数/套装信息 |

## 3. 测试用例矩阵

### 3.1 ISBN 与领域策略（`domain_test.dart`）

- ISBN-13 校验、噪声文本规范化/提取；
- 描述模板、描述校验（错误册数、缺空行、缺固定句、含“全套/本套包含”、旧描述重建）、年龄格式化；
- `stripLeadingTitleLine` 只移除单独标题行、保留正常第一句；
- `isIsbnLikeText` 识别 ISBN/条码/定价/97[89] 特征；OCR 只有 ISBN 字样/定价时也剔除图片；
- 本地分组的 5 套 fixture（2/2/8/4/8）、ISBN 图排除、通用命名、前缀分组、手动起始图、多书合影误检、超长组拆分、册数/标题提取；
- `PublishModePolicy`/`PricePolicy` 兼容行为；
- 设置默认值/JSON 持久化、本地 JSON 文件存储读写；
- 方向检测工具函数（行角度→旋转、横向评分）。

### 3.2 AI 视觉规划与套装信息（`domain_test.dart` / `network_clients_test.dart`）

- `OpenAiCompatibleVisionPlanner`
  - 解析带代码块的旋转/裁剪 JSON；请求体含 `reasoning_effort: none` 与 `data:image/jpeg;base64,`；校验方向 correction；解析分组 `[[1,2],[3,4]]`；
  - 拒绝非法旋转（45°）与过小/非法裁剪框；
- 控制器视觉流程：
  - AI 旋转/裁剪参数传给 `processPlanned`，校验补转（如 90° + 180° → 270°）后再处理；
  - AI 分组结果直接生成套装，输入联系表数量正确；
  - 连续两次规划失败后停止调用视觉规划，回退本地旋转/裁剪与本地分组；
- `OpenAiCompatibleSetInfoEnricher`
  - 先数册数再生成套装信息；解析 title（清理括号册数）、author、publisher、isbn、ageMin/ageMax、description；验证两次请求与 `bookCount`；
- 控制器套装信息：
  - AI 校正标题/作者/出版社/适龄/描述；
  - AI 描述不合规时保留校正字段并回退模板；
  - AI 数册数覆盖原册数，描述旧册数不一致时按新册数重建；
  - 待确认 ISBN 可由 AI 补全并标记 `AI_VISION`；
  - “系列系列”规范化、开头单独标题行清理。

### 3.3 图像处理（`image_processor_test.dart`）

- 原有：背景裁边（均匀/渐变）、旋转、多书合影识别（并排/重叠/散落/负样本）、内页不误判、方向兜底、gamma 提亮、非法字节抛 FormatException；
- 手动编辑 `editImage`：旋转 90° + 归一化裁剪 + gamma 提亮，尺寸/亮度验证；
- 计划处理 `processPlanned`：按原图归一化裁剪框在旋转后换算裁剪（颜色区域与尺寸验证 50×100 红区）；
- AI 路径仍执行 gamma 1.03 提亮。

### 3.4 网络客户端（`network_clients_test.dart`）

- 闲管家签名（MD5 示例值）、create payload 字段（类目/PV/价格/`service_support=""`/`book_data`）；
- `content` 清理开头单独标题行、保留正文第一句；
- 客户端签名请求、create/detail 解析、错误 code 抛 `ApiException`；
- 缺失凭据报 `NOT_CONFIGURED`；
- `product_id` 在 publish/detail/downShelf 中必须传数字类型；
- GitHub 图床上传（base64、commit sha、jsDelivr URL）、上传网络中断自动重试成功、重试 422 文件已存在复用、删除（缓存 sha/URL 解析/404 处理）、连接测试；
- 多 CDN 预热：
  - 首个镜像 404 时切换下一个可用镜像并返回该 URL；`waitMaxAttempts` 控制冷缓存重试；
  - 所有镜像 404 重试耗尽后抛 `IMAGE_HOST_ERROR`；
- 大模型查 ISBN、文本分组、册数估计、连接测试解析；
- 公开 ISBN 查询（MockClient 模拟豆瓣/360/Google/OpenLibrary）。

### 3.5 控制器发布与任务（`domain_test.dart`）

- 发布只发勾选套装；默认全选；全选/取消全选；
- 发布完整流程（E2E widget/flow）：上传 19 图（5 套 fixtures 过滤 ISBN 后）→ 每图 `waitUntilAvailable` → 创建 5 商品 → 发布 5 次 → 查询 detail 5 次 → 成功状态 22 → 清理 19 张图；`publishHadError=false`；任务 `已全部上架到闲鱼`；
- 部分失败任务恢复：只重试未完成套装；成功集合保存；
- 发布轮询容错：detail 连续 2 次抛异常后继续轮询并成功；
- 任务自动保存、恢复（过滤 ISBN 图、清理旧描述）、删除任务持久化；
- 手动编辑/移除图片更新照片与任务；
- `saveSetImagesToLocal` 保存整套并返回位置/数量、缺失套装错误；
- `updateSet` 校验非法 ISBN/册数/描述、合法修改及册数变化重建描述。

### 3.6 Widget/界面流程（`app_flow_test.dart`）

- 首页：无品牌段、无重复设置入口；固定“正式发布到闲鱼”文案；
- 选图：相册多选默认全选、托盘移除/清空/全选；
- 处理页：进度/取消（取消后不生成套装）；
- 确认页：去掉手动 AI/旋转入口；套装卡片不显示描述；可全选/单选/勾选发布；
- 图库：打开大图、切换原图/处理后；三个操作按钮同一行；手动编辑页无移除按钮；旋转/裁剪/保存后更新；保存整套调用保存器并提示；移除图片确认与最后一张保护；
- 设置页：闲管家/GitHub 配置编辑；三块连接测试；无旧无用文案；保存任务后从任务页恢复；
- 任务页：任务列表、删除任务、空状态；
- 发布完成页：全部/部分成功文案、失败告警。

## 4. 核心端到端场景（手工/真机）

1. **完整处理链**：选择 30 张书图 → AI 旋转/裁剪/提亮 → ISBN/OCR → AI 分组 → AI 数册数/信息/描述 → 确认页检查标题/册数/描述 → 任务保存。
2. **失败回退**：关闭/填错大模型 → 仍可用本地规则完成处理；恢复正确配置后重新处理。
3. **发品到闲鱼**：勾选部分套装 → 发布 → App 图片上传 GitHub → 多 CDN 探测 → 闲管家创建/上架 → 状态 22 → GitHub 本次图片清理；闲管家后台确认商品销售中/图片正常。
4. **手动修正**：图库 → 手动编辑（旋转、拖四角/四边裁剪、提亮）→ 保存；从套装移除图片；保存整套到本地相册 `Pictures/书集`。
5. **任务恢复**：处理完成后保存任务 → 杀掉 App 重启 → 任务页恢复 → 修改套装/重发未完成 → 删除任务。
6. **后台保活**：处理/发布过程中切后台/关屏，检查通知栏进度持续更新与任务完成。

## 5. 通过标准

- `flutter analyze` 无 error/warning；
- `flutter test` 全部通过（当前 120 项）；
- 真机冒烟：处理、手动编辑、保存本地、发品到闲鱼、任务恢复/删除、后台保活均可完成；闲鱼/闲管家侧商品状态正确，无“上传图片失败”类错误；
- 真实 AI 验证：31 张样本图旋转校验全部正立、裁剪无明显切书/留白、5 套分组正确、5 套册数 4/8/9/6/3 全部正确。

## 6. 测试报告模板

测试报告记录：执行日期/版本、`flutter analyze` 结果、`flutter test` 数量与结果、真实接口验证结果、已修复缺陷、未执行/受限项、结论。
