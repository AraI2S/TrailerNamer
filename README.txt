TrailerNamer v1.1.0
单文件预告片命名助手 · Windows PowerShell 5.1

使用
1. 解压整个 TrailerNamer 文件夹。可放到 Trailer 根目录，也可放到其它固定位置。
2. 双击 Main.bat，选择一个视频；或把一个视频拖到 Main.bat 上，跳过选择窗口。
3. 在窗口中检查原名、实际媒体参数和建议名称。直接修改建议名称（不含扩展名）。
   IMDb 核对：打开已知历史 IMDb 条目或搜索页面。打开视频：使用系统默认播放器。
   切换 IMAX：只改名称标签；1.43 特殊版本请自行核对。恢复建议：放弃当前编辑。
4. 确认重命名后，仅在原目录修改该文件名。取消、关闭窗口或换一个文件均不会执行改名。
   成功后直接关闭程序，不弹成功确认框；失败或日志写入异常仍提示。原有例外确认保留。

规则
- 片名采用历史 IMDb 显示主标题的大驼峰无空格形式，年份紧跟括号。
  Titles.json 内置过去整理的 36 个电影/素材系列（含非电影 Preshow）。
  此库是历史记录，不是实时联网核验；未知影片尝试解析名称，不编造未知年份。
  可在 IMDb 核对按钮打开浏览器，确认后自己编辑建议名。无自动网络请求。
- Trailer → TLR；Trailer F4 → TLR-F4；Special Look Trailer → TLR-SpecialLook；
  Teaser Trailer → TLR-Teaser；Official Trailer → TLR-Official；Final Trailer → TLR-Final。
  Final TLR、Trailer Final 同样归一；Official Final Trailer → TLR-OfficialFinal。
  International、Red Band、Green Band、Theatrical、Extended、First Look、Announcement + Trailer
  统一使用 TLR-类型大驼峰写法。For Your Consideration / FYC → TLR-ForYourConsideration，
  兼容 Trailer 前后写法、旧 TLR-FYC 及 Awards/Festival/Domestic/Main/Full/Promotional/Concept/Launch。
  仅针对明确类型词，不猜测未知描述。
  保留语言、Extended、RB、V2、括号和方括号内有意义的版本信息；不猜测 TLR 编号。
  不强行把 Preshow、AP、Prologue 等非 Trailer 类型改为 TLR。
- FFprobe 读取一条有效视频流及全部音轨；FFmpeg 可选，用于有限有效画幅抽样。
  不解码全片、不转码、不保存抽样图片、不计算哈希。
  3840/4096 宽按 4K 档省略；1920 宽 [1080P]；2048 [2K]；7680/8192 [8K]；
  历史特殊 2976/3240 宽按 [3K]。其它已知宽度使用常规档位，未知档位使用实际宽×高。
  分辨率指编码尺寸，不代表原生拍摄分辨率。FFprobe 失败时保留可识别的原标签（包括 4K），
  不声称已核实；确认时提示例外。无法识别结构时保留清理后的原名供人工修改。
- IMAX：按实际 DAR（含 SAR）判断明显 Scope 容器，通常移除标记；原 1.43 标识保留待核查。
  高容器不是扩展画幅证据。对显示比例 1.73–2.07 的待核查预告片，自动尝试有限画面调查。
  最多 12 次跳转，每次读取一张 320x180 灰度图；每次等待最多 5 秒，总抽样预算约 30 秒。
  同时发现至少两处约 1.85/1.90 与两处约 2.10–2.80 的有效画面（横向黑边、边界居中、
  有足够画面细节，且各组的两次出现相隔至少 7% 时长或 1 秒），提前结束并建议 IMAX。
  只观察抽样证据，不证明全片、IMAX 官方独占或拍摄规格；暗场、文字、柱状黑边及非标准构图
  尽量排除。若证据不足则沿用原名标记或不添加；不会仅凭抽样未发现变化自动删除 IMAX。
  名称建议窗口逐条显示抽样时间、有效 AR、类别及排除原因，可用切换 IMAX 手动纠正。
  1.43 标记、已人工核验记录、Scope 及非目标容器保持既有规则，跳过抽样。
  缺少 FFmpeg、解码/编译失败或超时则继续提供可编辑命名建议。
  如需仅看元数据，可用 Main.bat -SkipAR（也可带 -VideoPath 和路径）。
  KnownAR.json 只对过去研究过的精确同名同大小文件复用旧决定，不扩展到同一电影全部预告片。
- 清除通常的冗余技术尾缀及下划线/连续空格。已存在的区别标签（如 [444 10bit]、
  [DTS-HD MA 5.1]）保留；未知描述尽量保留。MASTER 固定绝对最后，扩展名不可改变。
- 同名冲突时建议基于当前文件元数据的短标签，或中性 Variant 编号；不比较其它文件内容，
  不认定重复或质量优劣。无论何时不覆盖目标文件，不删除任何视频。

安全与日志
- 改名前核对原文件大小和修改时间，并再次检查目标是否存在。
- 仅文件系统改名；大小写变更必要时经过临时名称，失败尝试恢复。
- Rename_History.jsonl 记录原路径、目标路径、大小和 intent/success，可用于人工追溯。
  不自动修改伴随文件（字幕、MASTER 配对等）；需要时分别运行。
- FFprobe 超时 12 秒；找不到 FFprobe 仍允许人工编辑/确认命名。

可选验收
Test_Rules.bat 只运行命名规则自检，不触碰媒体文件。包含独立示例及 292 条历史文件名回归样本。
实际运行的是 TrailerNamer.ps1 本身的 -SelfTest，不是另一套模拟实现。
执行结果写入 UPLOAD_THIS_TrailerNamer_Test.txt；如失败请上传该文件。
自检包含 71 个独立命名示例（含三种撇号字符）、292 条历史样本、6 个画幅命名
优先级案例和 6 张合成灰度图的原生分析测试；另测试多处证据判定。若 FFmpeg/FFprobe 可用，
还在系统临时目录生成短测试视频，验证实际跳转、灰度管道和分类，结束后清理。
可直接运行 Main.bat；自检不是每次启动的必要步骤。


v1.0.1 更新
- 修复 Pascal 函数中 Unicode 弯引号被 PowerShell 当作字符串定界符的问题。
- JSON 数组先赋值再枚举，兼容 Windows PowerShell 5.1 的数组返回行为。
- 应用、窗口、主脚本与启动器统一使用 TrailerNamer。命名规则及历史数据保留。
- 旧目录可直接覆盖同名文件；旧 Propose.ps1 不再使用，可手动移除。不要删除历史日志。


v1.0.2 更新
- 移除正常重命名后的成功消息框，成功后直接退出。保留错误提示、例外确认、日志及原命名逻辑。


v1.0.3 更新
- 修复 Final Trailer 仅缩写 Trailer 导致 Final TLR 的问题；Final 类型整体转换为 TLR-Final。
- 扩展明确的常见 Trailer 类型短码；兼容旧建议名 Final TLR、无年份的已知影片。
- 保留独立的 IMAX、版本标签、分辨率和 MASTER 规则。成功后仍直接退出。
- 新增 26 条专项自检样本，原 292 条历史样本保持不变。


v1.1.0 更新
- 统一 For Your Consideration / FYC → TLR-ForYourConsideration，并扩充常见类型。
- 新增 ActiveAR.ps1 / ActiveAR.cs：自动有限抽样有效画幅，根据重复出现的宽/高画面提出 IMAX 建议。
- 保留历史确认、人工切换、1.43、分辨率、MASTER 及成功静默退出；不修改原视频内容。
- 新增真实程序自检入口中的画幅分类、证据优先级与 FFmpeg 集成测试。
