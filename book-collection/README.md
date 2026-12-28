# 书集（Book Collection）

个人图书整理与闲鱼发布工具：Flutter App 在手机本地完成选图、AI 视觉旋转/裁剪/分组、提亮、ISBN 识别、套装信息与商品描述生成，通过闲管家开放平台正式发布到闲鱼；商品图通过用户自己的 GitHub 仓库 + 多 CDN 镜像提供公网 URL。

## 文档

- `docs/PRD.md` — 产品需求（早期 v2.0 基线）
- `docs/ARCHITECTURE.md` — 架构分层、本地数据模型/ERD、闲管家直连契约、GitHub 图床与 ADR
- `docs/TEST_PLAN.md` — 测试方案与用例
- `docs/TEST_REPORT.md` — 测试执行报告
- `docs/prototype.html` — 早期交互原型（仅作界面参考，行为以当前代码为准）

> 以上 PRD / 架构 / 测试文档已按当前 `1.24.0` 代码更新。

## 目录

```text
book-collection/
├── apps/mobile/        # Flutter App（Dart 3，Android / iOS 一套代码）
├── docs/               # PRD / 架构与 ERD / 测试方案 / 测试报告 / 原型
└── legacy/             # 早期 Python / CDP 原型（只读参考）
```

## 当前主要功能

- **AI 视觉处理**：使用设置里配置的大模型（如 DeepSeek `deepseek-flash`）识别每张图的旋转角度与裁剪框，处理后再校验方向并自动补转；文本/API 失败时回退本地规则。
- **套装分组与册数**：把所有处理后的图片拼成编号联系表，由 AI 完成套装分组；逐套再审一次“图中有几本不同的书”，AI 数出的册数用于描述。
- **套装信息与描述**：结合套装实拍图、ISBN、OCR 和已知信息，由 AI 校正系列名/标题、作者、出版社、适龄范围并生成固定格式商品描述。
- **手动兜底**：看图页支持从手机相册添加图片到套装、手动旋转/四角四边拖动裁剪/提亮、从套装移除；保存整套可选「处理后图片（保持原始像素分辨率）」或「原图（原始文件不重新压缩）」。
- **ISBN**：ML Kit 条码优先 + OCR 兜底；失败时大模型/公开图书数据源查找，可人工编辑。
- **发品到闲鱼**：客户端直连闲管家签名 API 创建商品并正式发布到闲鱼；图片上传 GitHub 后自动探测多 CDN 镜像并确认公网可访问后再提交；发布成功后清理本次 GitHub 图片。
- **任务**：处理完成后自动保存任务，可恢复继续编辑/发布、删除任务。
- **后台续跑**：前台服务 + WakeLock + 通知栏进度，切后台/关屏继续处理。

## 使用前配置（App 设置页）

1. **闲管家**：填写 AppKey、AppSecret，保存后自动查询授权店铺。
2. **GitHub 图床**：填写 Fine-grained Token（仅授权图床仓库，`Contents: Read and write`）、仓库与分支。
3. **大模型**：填写 OpenAI 兼容接口地址、模型（需支持图片输入，如 `deepseek-flash`）与 API Key。

> AppKey/AppSecret、GitHub Token、AI API Key 只保存在手机 App 私有存储中，不硬编码进代码/APK。
> 配置大模型后，压缩后的图片会发送给所配置的大模型接口用于识别旋转/裁剪/分组和生成描述。

## 开发与测试

```bash
cd apps/mobile
flutter pub get
flutter analyze
flutter test            # 当前 121 项全部通过
flutter build apk --release --target-platform android-arm64
```

当前版本：`1.24.0`（`pubspec.yaml`）。

## 已知限制

- iOS 端未做真机验证；本项目主要在 Android 真机使用。
- 大模型未配置或不支持图片输入时，旋转/裁剪/分组回退本地启发式规则。
- 后台保活依赖 Android 前台服务与系统电池优化设置，不同厂商 ROM 可能存在差异。
