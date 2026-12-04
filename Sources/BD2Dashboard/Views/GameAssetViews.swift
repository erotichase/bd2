import AppKit
import BD2Account
import SwiftUI

enum GameKeeTheme {
    static let brandBlue = Color(red: 0.13, green: 0.62, blue: 0.98)
    static let brandBlueDark = Color(red: 0.08, green: 0.49, blue: 0.85)
    static let cardBackground = Color(nsColor: .controlBackgroundColor)

    static func rarityGradient(grade: Int, maxGrade: Int = 5) -> LinearGradient {
        let normalized = maxGrade == 4 ? grade : (grade >= 5 ? 4 : grade)
        switch normalized {
        case 4...:
            return LinearGradient(
                colors: [
                    Color(red: 0.87, green: 0.78, blue: 0.54),
                    Color(red: 0.64, green: 0.54, blue: 0.30)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case 3:
            return LinearGradient(
                colors: [
                    Color(red: 0.57, green: 0.40, blue: 0.76),
                    Color(red: 0.36, green: 0.22, blue: 0.54)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case 2:
            return LinearGradient(
                colors: [
                    Color(red: 0.32, green: 0.56, blue: 0.80),
                    Color(red: 0.19, green: 0.37, blue: 0.58)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        default:
            return LinearGradient(
                colors: [
                    Color(red: 0.46, green: 0.48, blue: 0.53),
                    Color(red: 0.29, green: 0.31, blue: 0.35)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    static func titleBannerGradient() -> LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.82, green: 0.18, blue: 0.14),
                Color(red: 0.94, green: 0.48, blue: 0.16),
                Color(red: 0.74, green: 0.13, blue: 0.12)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    static func elementColor(_ element: Int) -> Color {
        switch element {
        case 0: return .blue
        case 1: return .red
        case 2: return .green
        case 3: return .orange
        case 4: return .purple
        default: return .secondary
        }
    }
}

struct GameSpriteImage: View {
    let store: GameAssetStore
    let spriteName: String?
    var fallbackSymbol: String = "photo"
    var contentMode: ContentMode = .fit

    var body: some View {
        if let nsImage = store.loadNSImage(named: spriteName) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: contentMode)
        } else {
            Image(systemName: fallbackSymbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.secondary.opacity(0.75))
        }
    }
}

struct TitleRibbonBadge: View {
    let title: String
    let store: GameAssetStore
    let accentSpriteName: String?

    var body: some View {
        HStack(spacing: 6) {
            if let accentSpriteName, store.loadNSImage(named: accentSpriteName) != nil {
                GameSpriteImage(store: store, spriteName: accentSpriteName, contentMode: .fill)
                    .frame(width: 22, height: 22)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: 1))
            }
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 1, x: 0, y: 1)
                .lineLimit(1)
        }
        .padding(.leading, accentSpriteName != nil ? 4 : 14)
        .padding(.trailing, 16)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(GameKeeTheme.titleBannerGradient())
        )
        .overlay(
            Capsule()
                .stroke(Color.yellow.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: Color.orange.opacity(0.25), radius: 3, x: 0, y: 1)
    }
}

struct CharacterPortraitBox: View {
    let store: GameAssetStore
    let spriteName: String?
    var grade: Int = 5
    var elementSpriteName: String? = nil
    var plusLevel: Int? = nil
    var charLevel: Int? = nil
    var size: CGFloat = 96
    var cornerRadius: CGFloat = 8

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(GameKeeTheme.rarityGradient(grade: grade, maxGrade: 5))

            GameSpriteImage(store: store, spriteName: spriteName, fallbackSymbol: "person.fill", contentMode: .fill)
                .frame(width: size, height: size)
                .clipped()

            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    if let elementSpriteName, store.loadNSImage(named: elementSpriteName) != nil {
                        GameSpriteImage(store: store, spriteName: elementSpriteName, contentMode: .fit)
                            .frame(width: max(16, size * 0.22), height: max(16, size * 0.22))
                            .padding(3)
                    }
                    Spacer(minLength: 0)
                    if let plusLevel {
                        Text("+\(plusLevel)")
                            .font(.system(size: max(10, size * 0.13), weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(plusLevel >= 5 ? Color.orange.opacity(0.92) : Color.black.opacity(0.62)))
                            .padding(4)
                    }
                }
                Spacer(minLength: 0)
                if let charLevel {
                    HStack {
                        Text("Lv.\(charLevel)")
                            .font(.system(size: max(9, size * 0.12), weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.62)))
                        Spacer(minLength: 0)
                    }
                    .padding(4)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(Color.white.opacity(0.22), lineWidth: 1)
        )
    }
}

struct EquipmentIconBox: View {
    let store: GameAssetStore
    let equip: EnrichedEquipment
    var size: CGFloat = 68

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(GameKeeTheme.rarityGradient(grade: equip.grade, maxGrade: 4))

            GameSpriteImage(store: store, spriteName: equip.iconSpriteName, fallbackSymbol: "shield.fill", contentMode: .fit)
                .padding(6)

            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    Text(equip.fullGradeTag)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.62)))
                    Spacer(minLength: 0)
                    if equip.record.lockFlag != 0 {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                            .padding(2)
                            .background(Circle().fill(Color.black.opacity(0.58)))
                    }
                }
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    Text("+\(equip.record.level)")
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.65)))
                    Spacer(minLength: 0)
                    if let wearerSprite = equip.equippedByPortraitSpriteName,
                       store.loadNSImage(named: wearerSprite) != nil {
                        GameSpriteImage(store: store, spriteName: wearerSprite, contentMode: .fill)
                            .frame(width: 20, height: 20)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.green, lineWidth: 1.2))
                    }
                }
            }
            .padding(3)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.22), lineWidth: 1))
    }
}

struct ItemTileCard: View {
    let store: GameAssetStore
    let spriteName: String?
    let name: String
    let countText: String
    var fallbackSymbol: String = "shippingbox.fill"
    var tileSize: CGFloat = 68

    var body: some View {
        VStack(spacing: 5) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.25, green: 0.27, blue: 0.32), Color(red: 0.16, green: 0.18, blue: 0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                GameSpriteImage(store: store, spriteName: spriteName, fallbackSymbol: fallbackSymbol, contentMode: .fit)
                    .padding(7)
                    .frame(width: tileSize, height: tileSize)
                Text(countText)
                    .font(.system(size: 10, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.72)))
                    .padding(3)
            }
            .frame(width: tileSize, height: tileSize)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 1))

            Text(name)
                .font(.caption2)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: tileSize + 8)
        }
    }
}

enum CDKVisualParser {
    struct Visual {
        let spriteName: String
        let fallbackSymbol: String
        let countText: String
    }

    static func parse(item: PublicCDKItem) -> Visual {
        let text = item.rewardName + " " + item.title
        let count = item.rewardCount.map(String.init) ?? extractFirstIntString(text) ?? ""

        if text.contains("毒蛇") {
            return Visual(spriteName: "icon_equipment4504_88", fallbackSymbol: "hand.raised.fill", countText: count)
        }
        if text.contains("装饰") {
            return Visual(spriteName: "currency_decoexchage_l_272", fallbackSymbol: "circle.grid.2x2.fill", countText: count)
        }
        if text.contains("粉") || item.rewardType == 5 {
            return Visual(spriteName: "currency_hopepowder_l_17", fallbackSymbol: "sparkles", countText: count)
        }
        if text.contains("抽") || text.contains("券") || text.contains("票") || item.rewardType == 2 || item.rewardType == 3 {
            return Visual(spriteName: "icon_resource40002_79", fallbackSymbol: "ticket.fill", countText: count)
        }
        if text.contains("钻") || item.rewardType == 1 {
            return Visual(spriteName: "currency_dia1_3", fallbackSymbol: "diamond.fill", countText: count)
        }
        if text.contains("魔王") || text.contains("恶魔") {
            return Visual(spriteName: "currency_evilcastlecoin1_12", fallbackSymbol: "crown.fill", countText: count)
        }
        if text.contains("奖牌") || text.contains("决斗") {
            return Visual(spriteName: "currency_pvpmedal1_12", fallbackSymbol: "rosette", countText: count)
        }
        if text.contains("金") || text.contains("币") {
            return Visual(spriteName: "currency_gold1_6", fallbackSymbol: "dollarsign.circle.fill", countText: count)
        }
        if text.contains("史莱姆") || text.contains("经验") {
            return Visual(spriteName: "icon_resource100002_153", fallbackSymbol: "drop.fill", countText: count)
        }
        if text.contains("圣石") || text.contains("古石") || text.contains("晶") {
            return Visual(spriteName: "icon_resource100041_325", fallbackSymbol: "hexagon.fill", countText: count)
        }
        return Visual(spriteName: "icon_resource40002_79", fallbackSymbol: "gift.fill", countText: count)
    }

    private static func extractFirstIntString(_ text: String) -> String? {
        var digits = ""
        var capturing = false
        for ch in text {
            if ch.isNumber {
                digits.append(ch)
                capturing = true
            } else if capturing {
                break
            }
        }
        return digits.isEmpty ? nil : digits
    }
}

struct CDKRewardCard: View {
    let store: GameAssetStore
    let item: PublicCDKItem
    let isRedeemed: Bool
    let isRedeeming: Bool
    let onRedeem: () -> Void
    let onCopy: () -> Void

    var body: some View {
        let visual = CDKVisualParser.parse(item: item)
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(isRedeemed ? Color.secondary.opacity(0.18) : GameKeeTheme.cardBackground)

                GameSpriteImage(store: store, spriteName: visual.spriteName, fallbackSymbol: visual.fallbackSymbol, contentMode: .fit)
                    .padding(10)
                    .opacity(isRedeemed ? 0.65 : 1.0)

                VStack {
                    HStack {
                        Text(isRedeemed ? "已兑换" : "可兑换")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(isRedeemed ? Color.gray.opacity(0.85) : GameKeeTheme.brandBlue)
                            )
                        Spacer()
                    }
                    Spacer()
                    HStack {
                        Spacer()
                        if !visual.countText.isEmpty {
                            Text(visual.countText)
                                .font(.caption.bold())
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .windowBackgroundColor).opacity(0.82)))
                        }
                    }
                }
                .padding(4)
            }
            .frame(width: 82, height: 74)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 1))

            if isRedeemed {
                Button(action: onCopy) {
                    Text(relativeAgeText ?? (item.deadline.isEmpty ? "复制兑换码" : item.deadline))
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            } else {
                Button(action: onRedeem) {
                    Text(isRedeeming ? "兑换中" : "一键兑换")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(GameKeeTheme.brandBlue)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(isRedeeming)
                .padding(.top, 4)
            }
        }
        .frame(width: 84)
        .help("\(item.code)\n\(item.rewardName)\n\(item.deadline)")
        .contextMenu {
            Button("复制兑换码 (\(item.code))", action: onCopy)
            Button("立即兑换", action: onRedeem)
        }
    }

    private var relativeAgeText: String? {
        guard let createdAt = item.createdAt, createdAt > 0 else { return nil }
        let days = max(0, Int(Date().timeIntervalSince1970 - TimeInterval(createdAt)) / 86_400)
        if days == 0 { return "今天更新" }
        if days == 1 { return "昨天更新" }
        return "\(days)天前更新"
    }
}
