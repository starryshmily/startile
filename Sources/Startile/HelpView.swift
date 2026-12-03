import SwiftUI

struct HelpView: View {
    @State private var selection = Topic.start

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Topic.allCases) { topic in
                    Button {
                        selection = topic
                    } label: {
                        Label(topic.rawValue, systemImage: topic.symbol)
                            .fontWeight(selection == topic ? .semibold : .regular)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                            .background(selection == topic ? Color.accentColor.opacity(0.16) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == topic ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(width: 174)
            .background(.bar)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(selection.rawValue)
                        .font(.largeTitle.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(selection.instructions, id: \.title) { entry in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.title)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            Text(entry.text)
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                                .textSelection(.enabled)
                        }
                    }
                }
                .frame(maxWidth: 650, alignment: .leading)
                .padding(26)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(selection)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 560, minHeight: 390)
    }
}

private enum Topic: String, CaseIterable, Identifiable {
    case start = "打开与关闭"
    case apps = "查找与启动应用"
    case tiles = "磁贴与群组"
    case folders = "文件夹与网页"
    case pages = "页面与锁定"
    case appearance = "外观与尺寸"
    case privacy = "隐藏应用"
    case backups = "备份与恢复"
    case about = "更新与反馈"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .start: "cursorarrow.rays"
        case .apps: "magnifyingglass"
        case .tiles: "square.grid.2x2"
        case .folders: "folder"
        case .pages: "rectangle.on.rectangle"
        case .appearance: "paintbrush"
        case .privacy: "lock"
        case .backups: "tray.and.arrow.down"
        case .about: "info.circle"
        }
    }

    var instructions: [(title: String, text: String)] {
        switch self {
        case .start:
            [
                ("唤起面板", "将鼠标移到屏幕左下角，按默认快捷键 ⌥ 空格，或再次打开 Startile。快捷键和触发角也能收起面板。点击面板外或按 Esc 可退出当前操作或关闭面板。"),
                ("设置热区", "打开「设置 → 唤起」，选择触发角。热区宽度和高度决定鼠标能触发的范围，横向和纵向偏移会把热区从所选角落向屏幕内部移动。选择「关闭」可停用触发角。"),
                ("录入快捷键", "在「设置 → 唤起」打开全局快捷键，点击当前键位，再按所需组合键或功能键。Esc 可取消录入。如果键位被其他应用占用，请换一个组合。"),
                ("快速打开搜索", "在「设置 → 唤起 → 搜索应用快捷键」录入所需键位。默认不设置。按下后会打开 Startile 并直接聚焦搜索框，面板已打开时也可以用它回到搜索框。点击圆箭头可清除键位。"),
                ("展开动画", "在「设置 → 唤起」开关触发角展开与收起动画。系统开启「减少动态效果」时，Startile 会减少相关动画。")
            ]
        case .apps:
            [
                ("启动与搜索", "顶部搜索支持中文、英文、拼音、拼音首字母和按字符顺序模糊匹配。例如输入 pt 可以找到 Photoshop。普通隐藏应用排在可见应用后面。用 ↑ 或 ↓ 选择结果，按回车打开选中项，未选中时打开第一项。"),
                ("排序与列表宽度", "双击「所有应用」可在 A–Z 和 Z–A 间切换。在「设置 → 应用列表」也可设定排序、显示左侧列表或调整宽度。直接左右拖动列表右边缘也可调整宽度。"),
                ("最近安装", "在「设置 → 应用列表 → 最近安装」可选择每天 0 点清零、每款应用显示 24 小时、一直显示最近 5 个，或关闭。没有符合条件的应用时，整个区块会收起。双击「最近安装」标题可关闭，在设置中重新开启。"),
                ("建议", "建议会结合使用时间、频率和当前时段排列应用。可在「设置 → 应用列表」开关建议、调整最多显示数量。双击「建议」标题也可快速关闭。"),
                ("刷新应用", "安装目录变化时，Startile 会自动刷新。也可在「设置 → 布局文件」点击「刷新应用列表」。滚动或鼠标靠近右边缘时会显示滚动条。")
            ]
        case .tiles:
            [
                ("固定、改名和移动", "从左侧把 App 拖入右侧群组，也可右键选择「固定到…」，再选群组或文件夹。右键磁贴可调整尺寸、改名或取消固定。磁贴别名只在 Startile 显示。存在多个页面时，可用「移动到…」跨页移动。"),
                ("拖动磁贴", "拖到相邻磁贴之间，其他磁贴会先让位，松手确认插入。放在另一张 App 磁贴中央会组建文件夹。右上方铅笔按钮可进入或完成布局编辑。"),
                ("多选拖动", "按住 ⌘ 逐个点击应用或文件夹，拖动任意一个选中项即可一起移动。拖动时显示缩略图堆叠与所选数量，文件夹以 1 × 1 预览，落位时沿用原尺寸，受目标群组的格数限制。松手前可预览插入位置。选中的应用可以一起移进文件夹。"),
                ("撤销布局操作", "按 ⌘Z 或右键空白处选择「撤销布局操作」，可依次撤销移动、删除或调整尺寸。一次批量移动可以一次撤销。"),
                ("自动排列磁贴", "右键页面空白处，勾选「自动排列磁贴」可紧凑排列本页各群组内的磁贴。取消勾选时保留现有排版，之后可以拖到任意空格，松手时吸附，并在磁贴之间留空。每页独立设置。"),
                ("创建与摆放群组", "在页面空白处右键，选择「新建群组」或「将文件夹添加为群组…」。双击群组标题改名，拖动标题可预览换位，也可拖到空处留出间距。手动摆放群组后，可在页面空白处右键选择「分组紧凑排列」，恢复群组之间的自动排布。"),
                ("组内格数与删除", "鼠标靠近群组右上角时会出现三横线菜单，可设定「组内每行格数」。在「删除」中选择「仅标签」会移除标题，磁贴留在原位，仍可拖动。选择「整个群组」会从面板移除群组和其中的磁贴。安装在 Mac 上的应用仍可从应用列表打开。「设置 → 磁贴与分组」可设置每行分组数、组间距和统一磁贴间距。")
            ]
        case .folders:
            [
                ("创建与整理文件夹", "把一个 App 拖到另一个 App 磁贴中央，或在群组菜单选择「添加文件夹」。右键 App 也可用它新建文件夹。也可从应用列表右键固定到文件夹。拖动 App 到文件夹上方短暂停留，看到文件夹高亮后松手，App 会缩小并吸入。"),
                ("打开、改名与移出", "点击文件夹打开。双击居中的标题改名，也可在磁贴右键菜单中改名。应用较多时，底部露出下一行的一半，可向下滚动查看。按住图标自由拖动，其他 App 会实时让位，松手才吸附并保存。拖出文件夹停留会收起原文件夹，到另一文件夹上停留可展开它并选择插入位置。靠近滚动区域的上下边缘可自动滚动。把应用拖回群组，或在文件夹内右键选择「移回分组」。只剩一个项目时，文件夹会自动还原为该项目磁贴。"),
                ("缩放文件夹", "拖动磁贴的四条边或四个角。预览随指针变化，松手后吸附到最近的格数，宽高均受组内每行格数限制。小文件夹预览最多显示 9 个图标，多格文件夹可在末格叠放。"),
                ("转成群组与解散", "右键文件夹磁贴，可选「将此文件夹添加为群组」或「解散文件夹」。"),
                ("网页磁贴", "在群组三横线菜单选择「添加网页…」，输入网址。右键网页磁贴的「设置图标」可获取网站图标、用纯色和文字制作图标，或选择本地图片。点击磁贴用默认浏览器打开网页。")
            ]
        case .pages:
            [
                ("新建和删除页面", "右键页面空白处可添加或删除页面。新页插在当前页后面，沿用第一页的版面宽度。只剩一页时，底部页码控制会隐藏。"),
                ("切换页面", "点击底部圆点或左右箭头，也可用触控板横滑、横向滚轮，或按住 Shift 滚动。触控板拖过半页松手会换页，没拖过半页会弹回。"),
                ("锁定单个页面", "右键空白处或打开群组菜单，可锁定当前页。锁定后仍可启动应用、切换或添加页面。"),
                ("锁定提示与解锁", "锁定后，锁按钮会从搜索栏右端弹出。点击锁按钮即可解锁，按钮会缩回搜索栏。也可从页面菜单解锁。锁定时点击编辑，铅笔图标会左右晃动。要重命名、拖动、修改布局或删除当前页，请先解锁。")
            ]
        case .appearance:
            [
                ("面板材质和圆角", "在「设置 → 外观」选择磨砂或液态玻璃。每种材质可单独保存浓度。窗口圆角默认随显示器尺寸调整，也可手动指定。"),
                ("窗口高度", "在「设置 → 外观」点击「调整高度…」。拖动顶部或底部留白滑块，主面板会实时预览。关闭设置窗口时保存。"),
                ("磁贴尺寸和统一圆角", "在「设置 → 磁贴与分组」可调整基础磁贴大小、图标占比和圆角。各尺寸磁贴共用一个圆角半径，小磁贴的半径最多为短边的一半。右键单张磁贴可改变它占用的格数。"),
                ("名称与自动取色", "可分别开关 App 名称和文件夹名称。小 App 磁贴只显示图标。打开自动取色后，App 磁贴根据图标配色生成背景，并尽量保留角标等图案细节。"),
                ("精确调整", "拖动滑块粗调，双击右侧数字可直接输入，按回车确认。有步进按钮的设置可逐个单位微调。悬停 ⓘ 查看说明和范围，点击圆箭头恢复该项默认值。")
            ]
        case .privacy:
            [
                ("普通隐藏与深度隐藏", "右键左侧应用，打开「隐藏」菜单。普通隐藏的应用可搜索到，深度隐藏的应用不出现在搜索结果。两种隐藏只影响 Startile 中的显示。"),
                ("查看或恢复普通隐藏应用", "右键应用或「所有应用」标题，选择「显示隐藏列表」。首次使用需设置并确认密码。解锁后，应用出现在列表底部，可右键恢复显示或转为深度隐藏。在「设置 → 隐藏应用」可选择解锁时长，或从右键菜单收起隐藏列表。"),
                ("查看或恢复深度隐藏应用", "进入「设置 → 隐藏应用」，在「深度隐藏」点击「打开列表…」并输入密码，可逐个恢复显示。关闭列表、切离该设置或关闭设置窗口后，下次查看需重新输密码。"),
                ("修改或找回密码", "在「设置 → 隐藏应用」可凭原密码修改，或设置三个备用问题。连续输错十次或点击「忘记密码…」时，答对任意一道已设置的问题可重设密码。")
            ]
        case .backups:
            [
                ("导出布局", "在「设置 → 布局文件」点击「导出布局…」，把页面、群组、固定项、布局选项和磁贴个性化保存为 JSON。"),
                ("导入布局", "在同一页点击「导入布局…」并选择 JSON 文件，确认后替换当前布局。要保留当前布局，先导出副本。")
            ]
        case .about:
            [
                ("查看版本与检查更新", "在「设置 → 关于」可看到当前版本。点击「检查更新」后，Startile 会从 GitHub 自动下载并校验新版。点击「安装更新」替换应用并重新打开，原有布局和设置会保留。"),
                ("反馈与支持", "在「设置 → 关于」点击「反馈与建议…」，会打开 GitHub 的反馈页面。也可在该页查看收款码或给项目点星。"),
                ("数据保存在哪里", "应用使用记录、隐藏设置和布局保存在本机。获取网页图标或主动检查更新时会联网，反馈通过浏览器提交。")
            ]
        }
    }
}
