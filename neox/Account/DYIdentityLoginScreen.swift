//
//  DYIdentityLoginScreen.swift
//  扫码登录页：一张二维码 + 一句状态。没有密码输入框 —— 凭证不该经过键盘。
//
//  为什么必须允许"不登录就走"：匿名身份本来就能取到大部分内容，
//  把登录做成强制门，等于用一个可选功能挡住整个发现页。
//

import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

struct DYIdentityLoginScreen: View {
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    var onChanged: () -> Void

    @State private var ticket: DYQRLoginTicket?
    @State private var status: String = "正在生成二维码…"
    @State private var failed = false
    @State private var polling = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let ticket, let image = QRCode.image(for: ticket.url) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 220, height: 220)
                        .padding(12)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityIdentifier("account.qr")
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(presentation.color(.listRow))
                        .frame(width: 220, height: 220)
                        .overlay {
                            if failed {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(presentation.color(.subtitle))
                            } else {
                                ProgressView()
                            }
                        }
                        .accessibilityIdentifier("account.qr.placeholder")
                }

                Text(status)
                    .font(.system(size: 14))
                    .foregroundStyle(presentation.color(.subtitle))
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("account.status")

                Button {
                    Task { await refresh() }
                } label: {
                    Label("重新生成", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("account.regenerate")

                Text("扫码只用于换取登录凭证；凭证存放在本机钥匙串，不上传、不打印。\n不登录也能继续用「发现」，只是少一部分来源。")
                    .font(.system(size: 12))
                    .foregroundStyle(presentation.color(.subtitle))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(presentation.color(.listBackground))
            .navigationTitle("登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("稍后") { dismiss() }
                        .accessibilityIdentifier("account.skip")
                }
            }
            .dyIMPresentation(scheme)
            .task { await refresh() }
        }
    }

    private func refresh() async {
        failed = false
        status = "正在生成二维码…"
        do {
            ticket = try await DYIdentityService.shared.generateTicket()
            status = "用手机扫一下，然后在手机上确认"
        } catch {
            failed = true
            status = "生成失败：\((error as NSError).localizedDescription)"
            return
        }
        guard !polling else { return }
        polling = true
        defer { polling = false }
        // 有上限地轮询（约 3 分钟）：过期就停，别把用户挂在无限请求上
        for _ in 0..<60 {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { return }
            do {
                switch try await DYIdentityService.shared.poll() {
                case .waiting:
                    status = "等待扫码…"
                case .scanned:
                    status = "已扫码，等你在手机上点确认"
                case .expired:
                    status = "二维码过期了，点「重新生成」"
                    return
                case .confirmed:
                    status = "登录成功"
                    onChanged()
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    dismiss()
                    return
                }
            } catch {
                status = "轮询出错：\((error as NSError).localizedDescription)"
                return
            }
        }
    }
}

/// 二维码渲染：CoreImage 直接出图，不引第三方库
enum QRCode {
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
