import BD2Account
import SwiftUI

struct CouponView: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 10) {
                    GameSpriteImage(store: model.assetStore, spriteName: "icon_resource40002_79", fallbackSymbol: "checkmark.shield.fill", contentMode: .fit)
                        .frame(width: 28, height: 28)
                    Text("CDK 兑换直连官方兑换接口（仅需游戏昵称），游戏运行中也可直接安全兑换，不会顶号下线。")
                        .font(.callout)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.green.opacity(0.1)))

                VStack(alignment: .leading, spacing: 12) {
                    Text("手动兑换 CDK").font(.headline)
                    HStack(spacing: 10) {
                        TextField("游戏昵称", text: $model.manualNickname)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                        TextField("输入兑换码（如 BD2...）", text: $model.manualCDK)
                            .textFieldStyle(.roundedBorder)
                        Button(model.redeeming ? "兑换中…" : "立即兑换") {
                            model.redeemCDK(model.manualCDK)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.redeeming)
                    }
                    if let notice = model.redeemNotice {
                        Text(notice)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 10).fill(GameKeeTheme.cardBackground))

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("公开可用 CDK 奖励墙").font(.headline)
                        Spacer()
                        Button(model.redeeming ? "兑换中…" : "全部一键兑换") {
                            model.redeemAllPendingCDKs()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.redeeming || model.publicCDKs.isEmpty)
                        Button(model.loadingCDKs ? "加载中…" : "刷新列表") {
                            model.loadPublicCDKs()
                        }
                        .disabled(model.loadingCDKs)
                    }

                    if model.publicCDKs.isEmpty {
                        Text("点击「刷新列表」可拉取最新公开兑换码，或直接在上方手动输入兑换。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 12)], spacing: 14) {
                            ForEach(model.publicCDKs) { item in
                                let redeemed = model.redeemedCDKs.first { $0.code.caseInsensitiveCompare(item.code) == .orderedSame }
                                let isDone = redeemed.map { $0.success || $0.errorName == "AlreadyUsed" } ?? false
                                CDKRewardCard(
                                    store: model.assetStore,
                                    item: item,
                                    isRedeemed: isDone,
                                    isRedeeming: model.redeeming,
                                    onRedeem: { model.redeemCDK(item.code) },
                                    onCopy: { model.copyCDKCode(item.code) }
                                )
                            }
                        }

                        Divider().padding(.vertical, 6)

                        ForEach(model.publicCDKs) { item in
                            let redeemed = model.redeemedCDKs.first { $0.code.caseInsensitiveCompare(item.code) == .orderedSame }
                            let visual = CDKVisualParser.parse(item: item)
                            HStack(spacing: 10) {
                                GameSpriteImage(store: model.assetStore, spriteName: visual.spriteName, fallbackSymbol: visual.fallbackSymbol, contentMode: .fit)
                                    .frame(width: 28, height: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.code)
                                        .font(.callout.bold())
                                        .textSelection(.enabled)
                                    Text([item.rewardName, item.deadline].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("复制") {
                                    model.copyCDKCode(item.code)
                                }
                                .buttonStyle(.bordered)
                                if let redeemed, redeemed.success || redeemed.errorName == "AlreadyUsed" {
                                    Text(redeemed.success ? "已兑换" : "账号已领")
                                        .font(.caption)
                                        .foregroundStyle(.green)
                                } else {
                                    Button("一键兑换") {
                                        model.redeemCDK(item.code)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(model.redeeming)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(GameKeeTheme.cardBackground))
                        }
                    }
                }

                if !model.redeemedCDKs.isEmpty {
                    Text("本账号兑换历史").font(.headline)
                    ForEach(model.redeemedCDKs, id: \.code) { row in
                        HStack {
                            Text(row.code).font(.callout.monospaced())
                            Spacer()
                            Text(row.message)
                                .font(.caption)
                                .foregroundStyle(row.success ? .green : .secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(GameKeeTheme.cardBackground))
                    }
                }
            }
            .padding(22)
        }
        .onAppear {
            if model.publicCDKs.isEmpty {
                model.loadPublicCDKs()
            }
        }
    }
}
