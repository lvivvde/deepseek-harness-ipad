import HarnessCore
import SwiftUI

struct NetworkStatus: View {
    @ObservedObject var model: AppModel
    @State private var check: WebCheck?
    @State private var running: Task<Void, Never>?
    @State private var cancelled = false

    var body: some View {
        Form {
            Section {
                Label(model.modelKeyConfigured ? "本次运行已配置密钥" : "本次运行未配置密钥", systemImage: "key")
                    .accessibilityIdentifier("network.model")
            } header: { Text("模型对话") } footer: {
                Text(model.modelKeyConfigured ? "仅检查本机配置。未验证密钥、余额或模型服务。" :
                        "请在工作台的模型设置中填写密钥。重启后需要重新配置。")
            }
            Section {
                if running != nil {
                    ProgressView("正在检查 GitHub…")
                    Button("取消检查", action: cancel).accessibilityIdentifier("network.cancel")
                } else {
                    if let check {
                        result(check)
                    } else {
                        Text(cancelled ? "已取消检查" : "尚未检查网页连接").foregroundStyle(.secondary)
                    }
                    Button("检查 GitHub 网页连接", action: start)
                        .accessibilityIdentifier("network.check")
                        .disabled(model.host == nil)
                }
            } header: { Text("网页读取") } footer: {
                Text("点按后通过原生网页通道读取 api.github.com 上本项目的公开主干。不会发送密钥或项目内容，不调用模型，也不执行 Git。")
            }
            Section {
                Text("Git 拉取").font(.headline)
                if model.boundPhase == "READY", let name = model.projects.first(where: { $0.id == model.boundProject })?.name {
                    Text("Linux 已就绪 · \(name)")
                } else {
                    Text("请先在运行状态中确认 Linux 已就绪，并绑定到目标工作区。")
                }
                Text("Git 在 Linux 中独立联网。可在仓库目录执行只读命令 git ls-remote origin HEAD 检查远端连接。")
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("网络检查")
        .onDisappear { cancel() }
    }

    @ViewBuilder private func result(_ check: WebCheck) -> some View {
        switch check.outcome {
        case .success:
            Label("已读到 GitHub 公开主干", systemImage: "checkmark.circle")
        case .http(let status):
            Text("GitHub 已响应，HTTP \(String(status))。未读取到主干。")
        case .failed(let code):
            Text(explanation(code)).foregroundStyle(.primary)
            Text(code.rawValue).font(.caption.monospaced()).foregroundStyle(.secondary)
        }
        if let dns = check.dnsMS {
            LabeledContent("DNS 解析", value: "\(dns) 毫秒").accessibilityIdentifier("network.dns")
        }
        if let connection = check.connectionMS {
            LabeledContent("建立 HTTPS 连接", value: "\(connection) 毫秒")
                .accessibilityIdentifier("network.connection")
        }
        if let handshake = check.tlsMS {
            LabeledContent("其中 TLS 握手", value: "\(handshake) 毫秒")
                .accessibilityIdentifier("network.tls")
        }
        if let first = check.firstByteMS {
            LabeledContent("连接后等待首字节", value: "\(first) 毫秒")
                .accessibilityIdentifier("network.firstByte")
        }
        LabeledContent("总耗时", value: "\(check.elapsedMS) 毫秒").accessibilityIdentifier("network.result")
    }

    private func explanation(_ code: WebCheck.Failure) -> String {
        switch code {
        case .blocked: return "解析结果包含不允许访问的地址，已在连接前停止。请检查 DNS 或换一个可信网络。"
        case .dns: return "无法解析 GitHub 域名，请检查网络和 DNS。"
        case .tls: return "TLS 握手失败，未能建立可信的 HTTPS 连接。请检查网络和设备时间。"
        case .offline: return "当前网络无法到达 GitHub，请确认已联网。"
        case .timeout: return "网页读取超时，稍后可重新检查。"
        case .connection: return "未能连接到 GitHub，请检查当前网络。"
        case .busy: return "网页请求较多，请稍后重试。"
        case .read, .send: return "传输中断，请检查网络后重试。"
        case .cancelled: return "已取消检查"
        case .invalidResponse: return "未收到预期的 GitHub 响应。"
        }
    }

    private func start() {
        guard let host = model.host, running == nil else { return }
        check = nil
        cancelled = false
        running = Task {
            let result = await host.checkPublicWeb()
            guard !Task.isCancelled else { return }
            check = result
            running = nil
        }
    }

    private func cancel() {
        guard let running else { return }
        running.cancel()
        self.running = nil
        cancelled = true
    }
}
