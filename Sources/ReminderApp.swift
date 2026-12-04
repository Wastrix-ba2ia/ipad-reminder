import SwiftUI
import UIKit
import Combine

// MARK: - 配色（与电脑版面板同一套纸面风格）
extension Color {
    static let paperTop   = Color(red: 254/255, green: 252/255, blue: 247/255)
    static let paperBottom = Color(red: 244/255, green: 239/255, blue: 228/255)
    static let ink        = Color(red: 38/255,  green: 36/255,  blue: 32/255)
    static let inkSoft    = Color(red: 124/255, green: 115/255, blue: 97/255)
    static let inkFaint   = Color(red: 156/255, green: 146/255, blue: 128/255)
    static let accent     = Color(red: 178/255, green: 74/255,  blue: 56/255)
    static let accentDeep = Color(red: 140/255, green: 58/255,  blue: 44/255)
    static let doneGreen  = Color(red: 96/255,  green: 116/255, blue: 96/255)
    static let rule       = Color(red: 228/255, green: 220/255, blue: 205/255)
    static let ruleSoft   = Color(red: 236/255, green: 230/255, blue: 218/255)

    static let timeColors: [Color] = [
        Color(red: 74/255,  green: 101/255, blue: 120/255),
        Color(red: 166/255, green: 108/255, blue: 72/255),
        Color(red: 106/255, green: 120/255, blue: 84/255),
        Color(red: 118/255, green: 102/255, blue: 124/255),
        Color(red: 166/255, green: 86/255,  blue: 74/255),
        Color(red: 92/255,  green: 98/255,  blue: 126/255)
    ]
    static func timeColor(_ i: Int) -> Color { timeColors[((i % timeColors.count) + timeColors.count) % timeColors.count] }
}

// MARK: - 数据
struct Item: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var time: String = "全天"
    var title: String = ""
    var note: String = ""
    var done: Bool = false
    var start: Date = Date()
    var doneAt: Date? = nil
}

struct StatRecord: Identifiable, Codable {
    var id: UUID = UUID()
    var title: String
    var start: Date
    var at: Date
}

private struct Payload: Codable {
    var day: String
    var deletedToday: Int
    var items: [Item]
    var stats: [StatRecord]
}

// MARK: - 存储
final class Store: ObservableObject {
    @Published var items: [Item] = []
    @Published var stats: [StatRecord] = []
    @Published var deletedToday: Int = 0
    private var day: String = ""

    private let key = "dailyWorkReminder.v1"

    init() {
        load()
        rolloverIfNeeded()
        seedIfEmpty()
        topUpFromHistory()
    }

    // 当天日期串
    static func dayString(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    static func stamp(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }

    func undoneCount() -> Int { items.filter { !$0.done }.count }
    // 只把「今天完成的」算进今日已完成，昨天留下来做参照的那条不占数
    func doneCount() -> Int {
        items.filter { item in
            guard item.done, let at = item.doneAt else { return false }
            return Calendar.current.isDateInToday(at)
        }.count + deletedToday
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let p = try? JSONDecoder().decode(Payload.self, from: data) else { return }
        day = p.day
        items = p.items
        stats = p.stats
        deletedToday = p.deletedToday
    }

    func save() {
        let p = Payload(day: day.isEmpty ? Store.dayString() : day,
                        deletedToday: deletedToday, items: items, stats: stats)
        if let data = try? JSONEncoder().encode(p) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// 跨天：清掉昨天及更早完成的条目，未完成的留着并保留起始时间；当天完成计数归零
    /// 清理完若清单不到 6 条，把最后完成的那一条留下来（保持已完成状态），
    /// 免得第二天一开屏清单被清空、看不到昨天收尾的那件事
    func rolloverIfNeeded() {
        let t = Store.dayString()
        if day.isEmpty { day = t; save(); return }
        guard day != t else { return }
        let calendar = Calendar.current
        let old = items
        let kept = old.filter { item in
            guard item.done else { return true }
            guard let at = item.doneAt else { return false }
            return calendar.isDateInToday(at)   // 今天刚完成但已跨零点的情况保留
        }
        var result = kept
        // 不足 6 条：从最近完成的往前补，把板面补到 6 条（这些是「昨天/之前完成的」参照）
        if result.count < 6 {
            let dropped = old.filter { item in
                !kept.contains(where: { $0.id == item.id }) && item.done && item.doneAt != nil
            }.sorted { ($0.doneAt ?? Date.distantPast) > ($1.doneAt ?? Date.distantPast) }
            for item in dropped where result.count < 6 {
                result.append(item)
            }
        }
        items = old.filter { item in result.contains(where: { $0.id == item.id }) }  // 维持原顺序
        deletedToday = 0
        day = t
        save()
        topUpFromHistory()
    }

    /// 板面不足 6 条时，用历史里的完成记录补满（这些是「之前完成」的参照行）
    func topUpFromHistory() {
        guard items.count < 6 else { return }
        var used = Set(items.map { $0.title })
        for s in stats.sorted(by: { $0.at > $1.at }) {
            if items.count >= 6 { break }
            guard !used.contains(s.title) else { continue }
            used.insert(s.title)
            items.append(Item(time: "全天", title: s.title, note: "",
                              done: true, start: s.start, doneAt: s.at))
        }
        save()
    }

    private func seedIfEmpty() {
        // v2：把电脑版面板里的真实清单作为初始数据
        let keyV2 = "seeded.v2"
        guard !UserDefaults.standard.bool(forKey: keyV2) else { return }
        UserDefaults.standard.set(true, forKey: keyV2)

        // 若之前装过旧版、里面还是那 3 条示例，就先清掉
        let oldSamples = ["查看三店后台与夜间留言", "打包发货", "回复客户咨询"]
        if !items.isEmpty && items.allSatisfy({ oldSamples.contains($0.title) }) {
            items = []
            stats = []
        }
        guard items.isEmpty else { return }

        let real: [(String, Bool)] = [
            ("金毛 郊狼 老虎 哈士奇 眼罩", true),
            ("金郊虎哈下巴以及牙齿以及配套", false),
            ("四款头骨生成上架包", false),
            ("狐狸头骨联系卡洛因完成收尾。", false),
            ("头骨展示网站收尾。", false),
            ("赠品广告签设计。", false),
            ("官网百度soso收录", true),
            ("官网助手工单故障排除。完善", true)
        ]
        let t = Date()
        for (title, done) in real {
            items.append(Item(time: "全天", title: title, note: "",
                              done: done, start: t, doneAt: done ? t : nil))
        }
        save()
    }

    // MARK: 操作
    func toggle(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].done.toggle()
        if items[i].done {
            let at = Date()
            // 之前完成的参照行重新打勾时，按现在重新起算，不继承旧起始时间
            if let old = items[i].doneAt, !Calendar.current.isDateInToday(old) {
                items[i].start = at
            }
            items[i].doneAt = at
            stats.append(StatRecord(title: items[i].title, start: items[i].start, at: at))
        } else {
            if let at = items[i].doneAt {
                if let s = stats.lastIndex(where: { $0.at == at && $0.title == items[i].title }) {
                    stats.remove(at: s)
                }
            }
            items[i].doneAt = nil
            // 之前完成的行取消勾选 = 重新开始做，从此刻计时
            if !Calendar.current.isDateInToday(items[i].start) { items[i].start = Date() }
        }
        save()
    }

    func remove(_ id: UUID) {
        // 删掉「之前完成」的参照行，不算进今日完成数
        if let item = items.first(where: { $0.id == id }),
           item.done, let at = item.doneAt, !Calendar.current.isDateInToday(at) {
            items.removeAll { $0.id == id }
            save()
            return
        }
        items.removeAll { $0.id == id }
        deletedToday += 1
        save()
    }

    func add(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        var time = "全天"
        var body = s
        // 开头的时间：9:00 / 09：00 + 空格
        let pattern = "^([0-9]{1,2}[:：][0-9]{2})\\s+"
        if let re = try? NSRegularExpression(pattern: pattern),
           let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r = Range(m.range, in: s) {
            time = String(s[r]).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "：", with: ": ")
            time = time.replacingOccurrences(of: ": ", with: ":")
            body = String(s[r.upperBound...])
        }
        var note = ""
        if let r = body.range(of: "——") {
            note = String(body[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            body = String(body[..<r.lowerBound])
        }
        body = body.trimmingCharacters(in: .whitespaces)
        s = body
        guard !s.isEmpty else { return }
        items.append(Item(time: time, title: body, note: note, start: Date()))
        save()
    }

    func minutes(_ s: StatRecord) -> Int {
        max(1, Int(s.at.timeIntervalSince(s.start) / 60))
    }

    func span(_ m: Int) -> String {
        if m < 60 { return "\(m) 分钟" }
        let hh = m / 60, mm = m % 60
        return mm == 0 ? "\(hh) 小时" : "\(hh) 小时 \(mm) 分"
    }
}

// MARK: - 电脑联动（问电脑「键鼠有没有在动」）
final class PCLink: ObservableObject {
    @Published var online = false
    @Published var idle: Int = 0
    @Published var lastOK: Date = Date(timeIntervalSince1970: 0)
    private var inFlight = false

    static var host: String {
        let raw = (UserDefaults.standard.string(forKey: "pcHost") ?? "192.168.1.95").trimmingCharacters(in: .whitespaces)
        if raw.isEmpty { return "192.168.1.95:19528" }
        return raw.contains(":") ? raw : raw + ":19528"
    }

    static var enabled: Bool {
        if UserDefaults.standard.object(forKey: "usePCIdle") == nil { return true }
        return UserDefaults.standard.bool(forKey: "usePCIdle")
    }

    func poll() {
        guard PCLink.enabled, !inFlight else { return }
        guard let url = URL(string: "http://" + PCLink.host + "/state") else { return }
        inFlight = true
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.5
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { data, _, _ in
            DispatchQueue.main.async {
                self.inFlight = false
                if let d = data,
                   let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                   let i = o["idle"] as? Int {
                    self.idle = i
                    self.lastOK = Date()
                    self.online = true
                } else {
                    self.online = false
                }
            }
        }.resume()
    }

    // 12 秒没有回应就算失联，退回按本机触摸判断
    var fresh: Bool {
        return online && Date().timeIntervalSince(lastOK) < 12
    }

    // 电脑上打好的字，取回来加进清单
    var onItems: (([String]) -> Void)?

    func pullPending() {
        guard PCLink.enabled else { return }
        guard let url = URL(string: "http://" + PCLink.host + "/pending") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.5
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let d = data,
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let arr = o["items"] as? [String],
                  !arr.isEmpty else { return }
            DispatchQueue.main.async { self.onItems?(arr) }
        }.resume()
    }
}

// MARK: - 主界面
struct RootView: View {
    @EnvironmentObject var store: Store
    @State private var showAdd = false
    @State private var showStats = false
    @State private var now = Date()
    @State private var confirmID: UUID? = nil
    // 防烧屏
    @AppStorage("antiBurnIn") private var antiBurnIn: Bool = true
    @State private var shiftIndex: Int = 0
    @State private var shiftAnchor: Date = Date()
    @State private var lastTouch: Date = Date()
    @State private var dimAmount: Double = 0
    // 右下角「关闭」：一键把屏幕休眠（亮度归零 + 全黑遮罩），轻触任意处唤醒
    @State private var sleeping = false
    @State private var savedBrightness: CGFloat = 0.7
    @Environment(\.scenePhase) private var scenePhase
    // 跟电脑联动：电脑键鼠有没有在动
    @StateObject private var pc = PCLink()
    @AppStorage("usePCIdle") private var usePCIdle: Bool = true
    @State private var lastPoll: Date = Date(timeIntervalSince1970: 0)
    @State private var lastPull: Date = Date(timeIntervalSince1970: 0)
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            VStack(spacing: 0) {
                header(h: h, w: w)
                listBlock(h: h, w: w)
                footer(h: h, w: w)
            }
            .padding(.horizontal, h * 0.044)
            .padding(.top, h * 0.026)
            .padding(.bottom, h * 0.016)
            .offset(x: antiBurnIn ? shiftOffset(h).width : 0,
                    y: antiBurnIn ? shiftOffset(h).height : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                LinearGradient(gradient: Gradient(colors: [.paperTop, .paperBottom]),
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            )
            .overlay(dimLayer(h: h))
            .overlay(sleepLayer(h: h))
        }
        .onReceive(tick) { t in
            now = t
            store.rolloverIfNeeded()
            // 每 2 秒问一次电脑
            if t.timeIntervalSince(lastPoll) >= 2 {
                lastPoll = t
                pc.poll()
            }
            // 每 5 秒取一次电脑上推过来的新事项
            if t.timeIntervalSince(lastPull) >= 5 {
                lastPull = t
                pc.pullPending()
            }
            guard antiBurnIn, !sleeping else {
                if dimAmount != 0 { dimAmount = 0 }
                return
            }
            // 有人用吗：电脑联动通着就以电脑键鼠为准，连不上才退回本机触摸
            let pcFresh = usePCIdle && pc.fresh
            let busy: Bool = pcFresh ? (pc.idle < 300) : (t.timeIntervalSince(lastTouch) < 300)
            if pcFresh && pc.idle < 300 { lastTouch = t }
            if busy {
                shiftAnchor = t
                if dimAmount != 0 { withAnimation(.easeInOut(duration: 0.4)) { dimAmount = 0 } }
            } else {
                // 人真走了：每 4 分钟轻微位移一次，避免固定像素长期发亮
                if t.timeIntervalSince(shiftAnchor) >= 240 {
                    shiftAnchor = t
                    withAnimation(.easeInOut(duration: 1.3)) {
                        shiftIndex = (shiftIndex + 1) % 4
                    }
                }
                // 5 分钟没人用，整屏慢慢压暗
                if dimAmount < 0.34 {
                    withAnimation(.easeInOut(duration: 15)) { dimAmount = 0.34 }
                }
            }
        }
        .onAppear {
            pc.onItems = { lines in
                for line in lines { store.add(line) }
            }
            // 面板常亮：由 App 顶住，不被「自动锁定」打断
            UIApplication.shared.isIdleTimerDisabled = !sleeping
        }
        .onChange(of: scenePhase) { p in
            // 从后台回到前台时，避免屏幕还停在黑屏
            if p == .active && sleeping { wakeUp() }
        }
        .sheet(isPresented: $showAdd) { AddSheet { text in store.add(text) } }
        .sheet(isPresented: $showStats) { StatsSheet(pc: pc) }
    }

    // 四个很小的偏移点，肉眼几乎看不出，但像素不再固定
    func shiftOffset(_ h: CGFloat) -> CGSize {
        let a = h * 0.004
        switch shiftIndex % 4 {
        case 1: return CGSize(width: a, height: 0)
        case 2: return CGSize(width: a, height: a * 0.7)
        case 3: return CGSize(width: 0, height: a * 0.7)
        default: return .zero
        }
    }

    @ViewBuilder func dimLayer(h: CGFloat) -> some View {
        ZStack {
            Color.black.opacity(dimAmount).ignoresSafeArea()
            if dimAmount > 0.05 {
                VStack(spacing: h * 0.006) {
                    Text("轻触唤醒").font(.system(size: h * 0.03, weight: .semibold))
                        .foregroundColor(.white.opacity(0.55))
                    Text("屏幕已自动压暗").font(.system(size: h * 0.018))
                        .foregroundColor(.white.opacity(0.3))
                }
                .opacity(min(1, dimAmount * 3))
            }
        }
        .allowsHitTesting(dimAmount > 0.05)
        .onTapGesture { lastTouch = Date() }
    }

    func touched() { lastTouch = Date() }

    // MARK: 休眠（右下角「关闭」）
    func goSleep() {
        savedBrightness = UIScreen.main.brightness
        sleeping = true
        dimAmount = 0
        // 先黑屏给反馈，同时把「禁止休眠」放掉，
        // 交给系统按「自动锁定」真正熄屏（背光全灭、整机低功耗待机）
        UIScreen.main.brightness = 0
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func wakeUp() {
        sleeping = false
        UIScreen.main.brightness = max(savedBrightness, 0.35)
        // 回来之后重新顶住，不让它自己再锁
        UIApplication.shared.isIdleTimerDisabled = true
        lastTouch = Date()
    }

    @ViewBuilder func sleepLayer(h: CGFloat) -> some View {
        if sleeping {
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: h * 0.008) {
                    Text("已休眠")
                        .font(.system(size: h * 0.028, weight: .semibold))
                        .foregroundColor(.white.opacity(0.16))
                    Text("系统将按「自动锁定」真正熄屏 · 点一下屏幕回来")
                        .font(.system(size: h * 0.018))
                        .foregroundColor(.white.opacity(0.09))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { wakeUp() }
            .ignoresSafeArea()
        }
    }

    // 顶部
    @ViewBuilder func header(h: CGFloat, w: CGFloat) -> some View {
        HStack(alignment: .top, spacing: h * 0.02) {
            VStack(alignment: .leading, spacing: h * 0.004) {
                HStack(spacing: h * 0.012) {
                    Circle().fill(Color.accent)
                        .frame(width: h * 0.015, height: h * 0.015)
                    Text("今日工作提醒")
                        .font(.system(size: h * 0.025, weight: .bold))
                        .foregroundColor(Color.inkSoft)
                }
                Text(greeting())
                    .font(.system(size: h * 0.082, weight: .heavy))
                    .foregroundColor(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                HStack {
                    Text(dateLine())
                        .font(.system(size: h * 0.026))
                        .foregroundColor(Color.inkSoft)
                    Spacer(minLength: h * 0.02)
                    Text(progressText())
                        .font(.system(size: h * 0.026, weight: .bold))
                        .foregroundColor(Color(red: 110/255, green: 101/255, blue: 85/255))
                }
                progressBar(h: h)
            }
            VStack(alignment: .trailing, spacing: 0) {
                Text(clockHM())
                    .font(.system(size: h * 0.084, weight: .light, design: .rounded))
                    .foregroundColor(Color.ink)
                    .monospacedDigit()
                Text(clockSS())
                    .font(.system(size: h * 0.026))
                    .foregroundColor(Color.inkFaint)
                    .monospacedDigit()
            }
        }
    }

    @ViewBuilder func progressBar(h: CGFloat) -> some View {
        let u = store.undoneCount(), d = store.doneCount()
        let ratio: CGFloat = (u + d) == 0 ? 0 : CGFloat(d) / CGFloat(u + d)
        ZStack(alignment: .leading) {
            Capsule().fill(Color.rule.opacity(0.75))
                .frame(height: h * 0.005)
            GeometryReader { g in
                Capsule().fill(Color.accent)
                    .frame(width: g.size.width * ratio, height: h * 0.005)
            }
            .frame(height: h * 0.005)
        }
        .frame(height: h * 0.005)
        .padding(.top, h * 0.014)
    }

    // 清单
    @ViewBuilder func listBlock(h: CGFloat, w: CGFloat) -> some View {
        let n = max(store.items.count, 1)
        let k: CGFloat = n <= 7 ? 1 : max(0.62, 7 / CGFloat(n))
        if store.items.isEmpty {
            VStack {
                Spacer()
                Text("清单是空的，点下面「＋ 添加」加一条")
                    .font(.system(size: h * 0.032))
                    .foregroundColor(Color.inkFaint)
                Spacer()
            }
        } else {
            VStack(spacing: 0) {
                ForEach(Array(store.items.enumerated()), id: \.element.id) { idx, item in
                    RowView(item: item, idx: idx, h: h, w: w, k: k, now: now, confirmID: $confirmID,
                            onToggle: { store.toggle(item.id) },
                            onDelete: { store.remove(item.id) },
                            onTouch: { touched() })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if idx != store.items.count - 1 {
                        Rectangle().fill(Color.rule)
                            .frame(height: 1)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder func footer(h: CGFloat, w: CGFloat) -> some View {
        HStack(spacing: h * 0.018) {
            // 左下角：版本号（用来确认装的是哪一版）
            Text(appVersion)
                .font(.system(size: h * 0.016, weight: .semibold, design: .monospaced))
                .foregroundColor(Color.inkFaint.opacity(0.85))
                .lineLimit(1)
                .fixedSize()
            Text("点一次=完成　滑动=删除")
                .font(.system(size: h * 0.021))
                .foregroundColor(Color.inkFaint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: h * 0.02)
            Text(pcLabel())
                .font(.system(size: h * 0.018, weight: .bold))
                .foregroundColor(Color.inkFaint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Button(action: { touched(); showStats = true }) {
                Text("统计")
                    .font(.system(size: h * 0.022, weight: .heavy))
                    .foregroundColor(Color.inkSoft)
                    .padding(.horizontal, h * 0.016)
                    .padding(.vertical, h * 0.006)
                    .background(Capsule().fill(Color.ink.opacity(0.05)))
            }
            .buttonStyle(PlainButtonStyle())
            Button(action: { touched(); showAdd = true }) {
                Text("＋ 添加")
                    .font(.system(size: h * 0.024, weight: .heavy))
                    .foregroundColor(Color(red: 252/255, green: 249/255, blue: 241/255))
                    .padding(.horizontal, h * 0.026)
                    .padding(.vertical, h * 0.008)
                    .background(Capsule().fill(Color.ink))
            }
            .buttonStyle(PlainButtonStyle())
            // 最右下角：一键休眠
            Button(action: { touched(); goSleep() }) {
                Text("关闭")
                    .font(.system(size: h * 0.022, weight: .heavy))
                    .foregroundColor(Color.inkSoft)
                    .padding(.horizontal, h * 0.020)
                    .padding(.vertical, h * 0.008)
                    .background(Capsule().stroke(Color.inkSoft.opacity(0.45), lineWidth: 1))
            }
            .buttonStyle(PlainButtonStyle())
        }
        .padding(.top, h * 0.014)
    }

    // 文本
    func greeting() -> String {
        let hh = Calendar.current.component(.hour, from: now)
        if hh < 6 { return "夜深了" }
        if hh < 9 { return "早上好" }
        if hh < 12 { return "上午好" }
        if hh < 14 { return "中午好" }
        if hh < 18 { return "下午好" }
        return "晚上好"
    }
    func dateLine() -> String {
        let c = Calendar.current
        let comp = c.dateComponents([.year, .month, .day, .weekday], from: now)
        let week = ["星期日","星期一","星期二","星期三","星期四","星期五","星期六"]
        let wi = (comp.weekday ?? 1) - 1
        return "\(comp.year ?? 0)年\(comp.month ?? 0)月\(comp.day ?? 0)日 · \(week[max(0, min(6, wi))])"
    }
    func progressText() -> String {
        let u = store.undoneCount(), d = store.doneCount()
        if u == 0 && d == 0 { return "今天还没有安排" }
        if u == 0 { return "今天全部完成 · 共 \(d) 件" }
        return "还剩 \(u) 件 · 已完成 \(d)"
    }
    func clockHM() -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: now)
    }
    func clockSS() -> String {
        let f = DateFormatter(); f.dateFormat = "ss"; return f.string(from: now)
    }
    // 左下角显示的版本号
    var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "v\(v)(\(b))"
    }

    // 右下角那行小字：电脑现在算不算「有人在用」
    func pcLabel() -> String {
        if !usePCIdle { return "电脑联动 关" }
        guard pc.fresh else { return "电脑 未连上" }
        if pc.idle < 300 { return "电脑 在用" }
        return "电脑 离开 \(pc.idle / 60) 分"
    }
}

// MARK: - 一行
struct RowView: View {
    let item: Item
    let idx: Int
    let h: CGFloat
    let w: CGFloat
    let k: CGFloat
    let now: Date
    @Binding var confirmID: UUID?
    let onToggle: () -> Void
    let onDelete: () -> Void
    let onTouch: () -> Void

    @State private var dx: CGFloat = 0
    @State private var dragging = false

    private var color: Color { Color.timeColor(idx) }

    // 从「添加到清单」的那一刻开始计时；点了完成就冻结，成为这一件的用时
    private var seconds: Int {
        let end = item.done ? (item.doneAt ?? now) : now
        return max(0, Int(end.timeIntervalSince(item.start)))
    }

    private var elapsedText: String {
        let s = seconds
        if item.done {
            if s < 60 { return "\(s)秒" }
            let m = s / 60
            if m < 60 { return "\(m)分" }
            let hh = m / 60, mm = m % 60
            return mm == 0 ? "\(hh)时" : "\(hh)时\(mm)分"
        }
        let hh = s / 3600, mm = (s % 3600) / 60, ss = s % 60
        if hh > 0 { return String(format: "%d:%02d:%02d", hh, mm, ss) }
        return String(format: "%02d:%02d", mm, ss)
    }

    private var subTimeText: String { item.time == "全天" ? "" : item.time }

    // 今天完成 / 之前完成（用来补满板面的参照行）
    private var doneLabel: String {
        guard let at = item.doneAt else { return "已完成" }
        return Calendar.current.isDateInToday(at) ? "已完成" : "之前完成"
    }

    var body: some View {
        ZStack {
            if confirmID == item.id {
                confirmBar
            } else {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                onTouch()
                                dragging = true
                                dx = v.translation.width
                            }
                            .onEnded { v in
                                let moved = v.translation.width
                                dx = 0
                                dragging = false
                                if abs(moved) >= w * 0.06 {
                                    withAnimation(.easeOut(duration: 0.15)) { confirmID = item.id }
                                } else if abs(moved) < 8 {
                                    onToggle()
                                }
                            }
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var content: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: h * 0.002) {
                Text(elapsedText)
                    .font(.system(size: h * 0.026, weight: .heavy, design: .monospaced))
                    .foregroundColor(item.done ? Color.doneGreen : color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if !subTimeText.isEmpty {
                    Text(subTimeText)
                        .font(.system(size: h * 0.016, weight: .bold))
                        .foregroundColor(Color.inkFaint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .frame(width: h * 0.19, alignment: .leading)

            VStack(alignment: .leading, spacing: h * 0.003) {
                HStack(spacing: h * 0.012) {
                    Text(item.title)
                        .font(.system(size: h * 0.056 * k, weight: .heavy))
                        .foregroundColor(item.done ? Color(red: 150/255, green: 142/255, blue: 128/255) : Color.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .overlay(
                            Group {
                                if item.done {
                                    Rectangle()
                                        .fill(Color(red: 186/255, green: 74/255, blue: 56/255))
                                        .frame(height: max(2, h * 0.0028))
                                }
                            }
                        )
                    if item.done {
                        Text(doneLabel)
                            .font(.system(size: h * 0.0175, weight: .bold))
                            .foregroundColor(Color.doneGreen)
                            .fixedSize()
                    }
                }
                if !item.note.isEmpty {
                    Text(item.note)
                        .font(.system(size: h * 0.023 * k))
                        .foregroundColor(item.done ? Color(red: 176/255, green: 169/255, blue: 155/255) : Color.inkSoft)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, h * 0.03)

            Rectangle()
                .fill(item.done ? Color(red: 206/255, green: 198/255, blue: 184/255) : color)
                .frame(width: h * 0.0045, height: h * 0.07)
                .clipShape(Capsule())
        }
        .padding(.vertical, h * 0.004)
        .offset(x: dragging ? dx : 0)
        .overlay(
            HStack {
                if dragging && dx > 0 { deletePill() }
                if dragging && dx <= 0 { Spacer(); deletePill() }
            }
        )
        .allowsHitTesting(true)
    }

    func deletePill() -> some View {
        Text(dx > 0 ? "← 删除" : "删除 →")
            .font(.system(size: h * 0.024, weight: .heavy))
            .foregroundColor(Color(red: 253/255, green: 246/255, blue: 240/255))
            .padding(.horizontal, h * 0.022)
            .padding(.vertical, h * 0.008)
            .background(Capsule().fill(Color(red: 204/255, green: 88/255, blue: 70/255)))
            .padding(.horizontal, h * 0.01)
    }

    var confirmBar: some View {
        HStack(spacing: h * 0.02) {
            Text("「\(item.title)」删掉吗？")
                .font(.system(size: h * 0.03, weight: .heavy))
                .foregroundColor(Color(red: 146/255, green: 58/255, blue: 44/255))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer(minLength: 0)
            Button(action: {
                withAnimation(.easeOut(duration: 0.15)) { confirmID = nil }
            }) {
                Text("取消")
                    .font(.system(size: h * 0.028, weight: .heavy))
                    .foregroundColor(Color(red: 118/255, green: 106/255, blue: 90/255))
                    .padding(.horizontal, h * 0.034)
                    .padding(.vertical, h * 0.012)
                    .background(Capsule().fill(Color(red: 240/255, green: 231/255, blue: 218/255)))
            }
            .buttonStyle(PlainButtonStyle())

            Button(action: {
                confirmID = nil
                onDelete()
            }) {
                Text("删掉")
                    .font(.system(size: h * 0.028, weight: .heavy))
                    .foregroundColor(Color(red: 253/255, green: 248/255, blue: 242/255))
                    .padding(.horizontal, h * 0.034)
                    .padding(.vertical, h * 0.012)
                    .background(Capsule().fill(Color(red: 190/255, green: 70/255, blue: 55/255)))
            }
            .buttonStyle(PlainButtonStyle())
        }
        .padding(.horizontal, h * 0.026)
        .padding(.vertical, h * 0.01)
        .background(
            RoundedRectangle(cornerRadius: h * 0.02)
                .fill(Color(red: 250/255, green: 240/255, blue: 234/255))
                .overlay(RoundedRectangle(cornerRadius: h * 0.02)
                    .stroke(Color(red: 226/255, green: 196/255, blue: 184/255), lineWidth: 1.5))
        )
        .padding(.horizontal, h * 0.004)
        .transition(.opacity)
    }
}

// MARK: - 添加
struct AddSheet: View {
    @Environment(\.presentationMode) var pm
    let onSave: (String) -> Void
    @State private var text: String = ""

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            VStack(alignment: .leading, spacing: 0) {
            Text("添加事项")
                .font(.system(size: h * 0.034, weight: .heavy))
                .foregroundColor(Color.ink)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(size: h * 0.03))
                    .foregroundColor(Color.ink)
                    .padding(.horizontal, h * 0.016)
                    .padding(.vertical, h * 0.012)
                    .background(Color.white.opacity(0.001))
                if text.isEmpty {
                    Text("例：10:30 打包发货 —— 缺货单当天回访")
                        .font(.system(size: h * 0.03))
                        .foregroundColor(Color.inkFaint.opacity(0.8))
                        .padding(.horizontal, h * 0.024)
                        .padding(.vertical, h * 0.022)
                        .allowsHitTesting(false)
                }
            }
            .onAppear {
                UITextView.appearance().backgroundColor = .clear
            }
            .frame(height: h * 0.2)
            .background(
                RoundedRectangle(cornerRadius: h * 0.02)
                    .fill(Color(red: 255/255, green: 254/255, blue: 251/255))
                    .overlay(RoundedRectangle(cornerRadius: h * 0.02)
                        .stroke(Color(red: 221/255, green: 211/255, blue: 193/255), lineWidth: 1.5))
            )
            .padding(.top, h * 0.018)

            Text("时间写在最前面可省略；备注用「——」隔开。换行可一次加多条。")
                .font(.system(size: h * 0.022))
                .foregroundColor(Color(red: 138/255, green: 129/255, blue: 114/255))
                .padding(.top, h * 0.016)

            HStack(spacing: h * 0.02) {
                Spacer()
                Button(action: { pm.wrappedValue.dismiss() }) {
                    Text("取消")
                        .font(.system(size: h * 0.03, weight: .heavy))
                        .foregroundColor(Color(red: 118/255, green: 106/255, blue: 90/255))
                        .padding(.horizontal, h * 0.044)
                        .padding(.vertical, h * 0.016)
                        .background(Capsule().fill(Color(red: 239/255, green: 231/255, blue: 217/255)))
                }
                .buttonStyle(PlainButtonStyle())

                Button(action: {
                    text.components(separatedBy: "\n").forEach { line in
                        if !line.trimmingCharacters(in: .whitespaces).isEmpty { onSave(line) }
                    }
                    pm.wrappedValue.dismiss()
                }) {
                    Text("保存")
                        .font(.system(size: h * 0.03, weight: .heavy))
                        .foregroundColor(Color(red: 252/255, green: 249/255, blue: 241/255))
                        .padding(.horizontal, h * 0.044)
                        .padding(.vertical, h * 0.016)
                        .background(Capsule().fill(Color.ink))
                }
                .buttonStyle(PlainButtonStyle())
            }
            .padding(.top, h * 0.026)
        }
        .padding(h * 0.04)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 250/255, green: 245/255, blue: 234/255).ignoresSafeArea())
        }
    }
}

// MARK: - 统计
struct StatsSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.presentationMode) var pm
    @AppStorage("antiBurnIn") private var antiBurnIn: Bool = true
    @AppStorage("usePCIdle") private var usePCIdle: Bool = true
    @AppStorage("pcHost") private var pcHost: String = "192.168.1.95"
    @ObservedObject var pc: PCLink

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("工作统计")
                        .font(.system(size: h * 0.034, weight: .heavy))
                        .foregroundColor(Color.ink)
                    Spacer()
                    Button(action: { pm.wrappedValue.dismiss() }) {
                        Text("关闭")
                            .font(.system(size: h * 0.026, weight: .heavy))
                            .foregroundColor(Color.inkSoft)
                            .padding(.horizontal, h * 0.03)
                            .padding(.vertical, h * 0.01)
                            .background(Capsule().fill(Color(red: 239/255, green: 231/255, blue: 217/255)))
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                .padding(.bottom, h * 0.014)

                HStack(spacing: h * 0.012) {
                    VStack(alignment: .leading, spacing: h * 0.004) {
                        Text("防烧屏")
                            .font(.system(size: h * 0.026, weight: .heavy))
                            .foregroundColor(Color.ink)
                        Text("每 4 分钟轻微位移 · 5 分钟无操作自动压暗")
                            .font(.system(size: h * 0.019))
                            .foregroundColor(Color.inkFaint)
                    }
                    Spacer()
                    Toggle("", isOn: $antiBurnIn)
                        .labelsHidden()
                }
                .padding(.bottom, h * 0.012)
                .overlay(Rectangle().fill(Color.rule).frame(height: 1), alignment: .bottom)

                HStack(spacing: h * 0.012) {
                    VStack(alignment: .leading, spacing: h * 0.004) {
                        Text("跟电脑联动")
                            .font(.system(size: h * 0.026, weight: .heavy))
                            .foregroundColor(Color.ink)
                        Text("电脑键鼠一有动作就保持全亮，人离开电脑才压暗")
                            .font(.system(size: h * 0.019))
                            .foregroundColor(Color.inkFaint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    Spacer()
                    Toggle("", isOn: $usePCIdle)
                        .labelsHidden()
                }
                .padding(.top, h * 0.012)
                .padding(.bottom, h * 0.01)

                HStack(spacing: h * 0.012) {
                    TextField("192.168.1.95:19528", text: $pcHost)
                        .font(.system(size: h * 0.022))
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .keyboardType(.numbersAndPunctuation)
                    Text(pc.fresh ? "已连上" : "未连上")
                        .font(.system(size: h * 0.02, weight: .bold))
                        .foregroundColor(pc.fresh ? Color.doneGreen : Color.accent)
                        .fixedSize()
                }
                .padding(.bottom, h * 0.014)
                .overlay(Rectangle().fill(Color.rule).frame(height: 1), alignment: .bottom)
                .onAppear { pc.poll() }

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if store.stats.isEmpty {
                            Text("还没有完成记录，回去点几行试试")
                                .font(.system(size: h * 0.03))
                                .foregroundColor(Color(red: 161/255, green: 150/255, blue: 130/255))
                                .padding(.vertical, h * 0.03)
                        }
                        ForEach(store.stats.reversed()) { s in
                            VStack(alignment: .leading, spacing: h * 0.006) {
                                Text(s.title)
                                    .font(.system(size: h * 0.03, weight: .heavy))
                                    .foregroundColor(Color.ink)
                                Text("完成 \(Store.stamp(s.at))　　用时 \(store.span(store.minutes(s)))　　开始 \(Store.stamp(s.start))")
                                    .font(.system(size: h * 0.023))
                                    .foregroundColor(Color.inkSoft)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, h * 0.014)
                            .overlay(
                                Rectangle().fill(Color.rule).frame(height: 1),
                                alignment: .bottom
                            )
                        }
                    }
                }
            }
            .padding(h * 0.04)
            .background(Color(red: 250/255, green: 245/255, blue: 234/255).ignoresSafeArea())
        }
    }
}

// MARK: - 入口
@main
struct ReminderApp: App {
    @StateObject private var store = Store()
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store)
        }
    }
}
