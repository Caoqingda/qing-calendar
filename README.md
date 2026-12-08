# 轻万年历（QingCalendar）

> 一款 **零第三方依赖、纯原生 Swift + SwiftUI** 打造的 macOS 菜单栏万年历工具。
> 集中国农历、二十四节气、法定节假日自动联网同步、实时天气与多日预报、macOS 系统日程（EventKit）、连续滚动月历与多主题皮肤于一体，极轻极快、不占 Dock 空间。

---

## 效果预览

| 雅致海蓝（Ocean） | 小清新青（Mint） | 落日暖橙（Sunset） | 樱花粉黛（Sakura） | 菜单栏与偏好设置 |
| :---: | :---: | :---: | :---: | :---: |
| <img src="docs/images/calendar-ocean.png" alt="雅致海蓝" width="210" height="162" /> | <img src="docs/images/calendar-mint.png" alt="小清新青" width="210" height="162" /> | <img src="docs/images/calendar-sunset.png" alt="落日暖橙" width="210" height="162" /> | <img src="docs/images/calendar-sakura.png" alt="樱花粉黛" width="210" height="162" /> | <img src="docs/images/calendar-settings.png" alt="偏好设置" width="185" height="162" /> |

---

## 快速安装

> 运行环境要求：**macOS 14.0+（Apple Silicon arm64）**

### 方式一：直接下载 DMG 安装包（推荐，开箱即用）

1. **[⬇️ 点击直接下载 Mac 安装包：轻万年历-macOS-arm64.dmg](https://github.com/Caoqingda/qing-calendar/raw/main/releases/%E8%BD%BB%E4%B8%87%E5%B9%B4%E5%8E%86-macOS-arm64.dmg)**
2. 双击挂载镜像，将 **轻万年历.app** 拖入右侧的 **Applications（应用程序）** 文件夹
3. 首次打开如遇 macOS 提示“无法验证开发者”或应用已损坏（未经过 Apple 公证），在终端执行一行命令移除隔离属性即可：

```bash
xattr -cr /Applications/轻万年历.app
open /Applications/轻万年历.app
```

4. 如需在日历弹窗中查看或新建系统日程（含已同步的 iCloud / Exchange / QQ 日历），首次打开时允许「访问日历」权限即可。

### 方式二：从源码一键编译安装（适合二次改造）

仅需 macOS 自带的 **Command Line Tools**（`xcode-select --install`），无需安装完整 Xcode，零第三方依赖：

```bash
git clone https://github.com/Caoqingda/qing-calendar.git
cd qing-calendar
bash build.sh
open /Applications/轻万年历.app
```

如需重新打包对外分发的 `.dmg` 安装包：

```bash
bash package-dmg.sh
```

---

## 核心功能一览

- **高度可定制的顶部菜单栏**
  - 支持自由组合显示：日历图标、公历日期（`12月4日`）、星期、当前时间、农历、以及当前城市实时天气温度
  - 全局快捷键 **`⇧⌘P`** 随时秒开 / 收起万年历弹窗，不占 Dock 栏
- **完整的中国农历与法定节假日引擎**
  - 内置农历（干支纪年、生肖、闰月、初一月名）、二十四节气与常见传统/现代节日计算
  - **法定节假日 & 调休班次自动同步**：后台定期拉取最新官方年度放假安排并本地持久化缓存，离线时无缝回退至内置节假日表
  - 直观的 **「休」/「班」角标**、年度放假安排汇总与下一个节假日倒计时
- **丝滑连续滚动月历 & 区间统计**
  - 支持按周连续无缝滚动浏览，支持周一 / 周日起始切换、可选显示全年第几周（Week Numbers）
  - **多日区间统计**：选定起止日期即可自动统计总天数、工作日天数与休息日天数
  - 支持固定弹窗（Pin Popover）、键盘方向键快速选日期、一键返回今天、多格式一键复制当前选中日期
- **macOS 系统日程集成（EventKit）**
  - 读取系统日历中已同步的全部日历源（iCloud / Exchange / CalDAV / QQ 日历等），在月历格中展示日程色点
  - 右侧详情面板实时展示选中日期的全部日程，并支持**弹窗内快速新建日程**
- **实时天气与多日预报**
  - 支持在设置中配置城市，展示当前温度、天气图标与未来多日预报浮层，并可选择直接显示在顶部菜单栏
- **4 套精致主题皮肤**
  - 内置 **雅致海蓝 (`ocean`)**、**小清新青 (`mint`)**、**落日暖橙 (`sunset`)**、**樱花粉黛 (`sakura`)** 四套渐变主题，支持一键切换与开机自启

---

## 快捷键与操作

| 操作 | 功能 |
| :--- | :--- |
| `⇧⌘P` | 全局唤起 / 收起万年历弹窗 |
| 点击菜单栏项 | 切换万年历弹窗（右键打开快捷菜单：返回今天 / 偏好设置 / 退出） |
| 方向键 / 滚轮 | 连续滚动切换周与日期 |
| `Esc` | 关闭当前弹层或收起万年历 |

---

## 技术栈与架构设计

### 核心技术栈（零第三方依赖）

| 层级 | 技术选型 | 说明 |
| :--- | :--- | :--- |
| UI 与弹窗 | **SwiftUI + AppKit (`NSStatusItem` + `NSPopover`)** | 原生菜单栏常驻应用（`LSUIElement = true`），启动零延迟 |
| 农历与历法引擎 | **Foundation (`Calendar(.chinese)`) + 自定义节气/节假日计算** | 纯本地毫秒级计算并缓存单日 `CalendarDayInfo` |
| 节假日在线同步 | **URLSession + UserDefaults 缓存** | 7 天周期增量同步，线程安全 `NSLock` 读写，断网自动降级内置表 |
| 系统日程 | **Apple EventKit (`EKEventStore`)** | 原生只读/写入系统日历事件，支持多日历源与全天/时段日程 |
| 天气服务 | **URLSession + Combine** | 异步获取城市实时温度与多日预报并驱动菜单栏与弹窗联动刷新 |
| 全局热键 | **Carbon (`RegisterEventHotKey`)** | 注册系统级 `⇧⌘P` 唤起快捷键 |

### 系统架构图

```mermaid
flowchart TB
    subgraph Entry["入口与系统集成"]
        APP["AppDelegate\n(NSStatusItem 菜单栏 + NSPopover + ⇧⌘P 热键)"]
        SET["ThemeAndSettings\n(4套主题皮肤 / 菜单栏项开关 / 开机自启)"]
    end

    subgraph Services["数据与引擎层"]
        ENG["ChineseCalendarEngine\n(农历 / 二十四节气 / 区间工作日统计)"]
        HOL["HolidaySyncService\n(年度法定节假日联网同步 + 本地缓存兜底)"]
        EVT["CalendarEventService\n(EventKit 系统日历读取与快速新建)"]
        WTH["WeatherService\n(城市实时天气与多日预报)"]
    end

    subgraph Views["SwiftUI 视图层"]
        POP["CalendarPopoverView\n(连续滚动月历 / 节假日倒计时 / 日程区 / 键盘导航)"]
        PREF["SettingsView\n(主题 / 菜单栏定制 / 城市天气 / 节假日同步)"]
    end

    APP --> POP
    APP --> PREF
    APP --> SET
    POP --> ENG
    POP --> EVT
    POP --> WTH
    ENG --> HOL
    APP --> WTH
    PREF --> SET
    PREF --> HOL
    PREF --> WTH
```

---

## 目录结构（二次开发指引）

```text
QingCalendar/
├── build.sh                          # 一键生成 AppIcon.icns、编译、签名并安装到 /Applications
├── package-dmg.sh                    # 打包通用可分发的 releases/*.dmg 安装镜像
├── Sources/
│   ├── AppDelegate.swift             # 菜单栏 NSStatusItem、NSPopover 管理与 ⇧⌘P 全局热键
│   ├── ChineseCalendarEngine.swift   # 农历、节气、节假日角标与多日区间工作日统计引擎
│   ├── HolidaySyncService.swift      # 年度法定节假日与调休班次自动同步和本地缓存
│   ├── CalendarEventService.swift    # EventKit 系统日历权限、多源日程读取与快速创建
│   ├── WeatherService.swift          # 城市实时天气与未来多日预报拉取服务
│   ├── ThemeAndSettings.swift        # 4 套主题配色与用户偏好持久化
│   ├── CalendarPopoverView.swift     # 连续滚动月历、详情卡片、日程列表与键盘导航
│   └── SettingsView.swift            # 偏好设置窗口
└── releases/                         # 预编译 DMG 安装包
```

### 编译签名提示
- `build.sh` 默认使用 ad-hoc 签名（`codesign --sign -`）；若本机已配置自签名代码证书，可通过环境变量指定以保持系统日历权限跨版本稳定：

```bash
CODESIGN_IDENTITY="你的代码签名证书名" bash build.sh
```

---

## License

[MIT](LICENSE)
