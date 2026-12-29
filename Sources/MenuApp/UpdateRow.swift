import SwiftUI

struct UpdateRow: View {
    let hub: Hub
    private var update: SoftwareUpdate { hub.update }

    var body: some View {
        LabeledContent("软件更新") {
            HStack(spacing: 9) {
                if !update.installing {
                    Link(update.releaseVersion.description, destination: ProjectLinks.notes(update.releaseVersion))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(String(localized: "版本 \(update.releaseVersion.description)，查看发行说明"))
                        .help("查看发行说明")
                }
                switch update.phase {
                case .idle, .current:
                    if update.phase == .current { Text("已是最新").foregroundStyle(.secondary) }
                    Button("检查更新") { update.check() }
                case .checking: progress("正在检查")
                case .found:
                    if BrewUpgrade.managed {
                        if update.driverChanges { Text("含音频组件").foregroundStyle(.secondary) }
                        Button("更新") { update.install() }
                    } else {
                        Link("迁移说明", destination: ProjectLinks.migrate)
                    }
                case .waiting:
                    Text("等待空闲").foregroundStyle(.secondary)
                    Button("取消") { update.cancelWaiting() }
                case .synchronizing: progress("正在核对版本")
                case .building: progress("正在构建并安装")
                case .finishing: progress("等待空闲后重新打开")
                case .restarting: progress("正在重新打开")
                case .failed(let error):
                    Text(NSLocalizedString(error.rawValue, comment: "Update error")).foregroundStyle(.secondary)
                    Button("重试") {
                        if update.candidate == nil || [.pending, .manifest, .offline].contains(error) {
                            update.check()
                        } else {
                            update.install()
                        }
                    }
                }
            }
        }
        .contextMenu {
            if !update.installing && update.phase != .checking {
                Button("检查更新") { update.check() }
            }
            Button("复制诊断信息") { hub.copyDiagnostics() }
        }
    }

    private func progress(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(text).foregroundStyle(.secondary)
        }
    }
}
