//
//  DYBilibiliLoginScreen.swift
//  B 站登录界面：账号 + 密码（+ 验证码状态如实提示）。
//
//  三条规矩：
//   1. 密码框 `SecureField`，不落日志、不进 UserDefaults；
//   2. 失败要说人话（账号或密码不对 / 需要验证码 / 风控），不许统一"登录失败"；
//   3. 需要验证码时**不假装能过**：极验那套还没接，直接引导去扫码（那条路是通的）。
//

import SwiftUI

struct DYBilibiliLoginScreen: View {
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var message: String?
    @State private var failed = false

    private var canSubmit: Bool {
        !busy && !username.trimmingCharacters(in: .whitespaces).isEmpty && password.count >= 6
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("手机号 / 邮箱 / 用户名", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("bili.login.username")
                    SecureField("密码", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("bili.login.password")
                } header: {
                    Text("Bilibili 账号")
                } footer: {
                    Text("密码只用 B 站公钥在本机加密后提交，不保存明文。"
                         + "B 站内容（推荐流、播放）不登录也能看；登录后用来看关注 / 收藏 / 历史。")
                }

                if let message {
                    Section {
                        Text(message)
                            .foregroundStyle(failed ? DYDesign.Palette.danger : DYDesign.Palette.textSecondary)
                            .accessibilityIdentifier("bili.login.message")
                    }
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView() } else { Text("登录") }
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("bili.login.submit")

                    Button("改用扫码登录") {
                        // 需要验证码（极验）时就该走扫码：那条路已经能用
                        message = "扫码登录：我的 → 数据源 → 哔哩哔哩 → 扫码"
                    }
                    .accessibilityIdentifier("bili.login.useqr")
                }
            }
            .navigationTitle("登录 Bilibili")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("bili.login.cancel")
                }
            }
            .accessibilityIdentifier("bili.login")
        }
    }

    private func submit() async {
        busy = true; failed = false; message = nil
        defer { busy = false }
        // 先问一次"这次要不要验证码"：要就直接说，不白白提交一次密码
        if await DYBilibiliPasswordLogin.captcha() != nil {
            failed = true
            message = DYBilibiliLoginError.needCaptcha(gt: "", challenge: "", token: "").errorDescription
            return
        }
        do {
            let cookies = try await DYBilibiliPasswordLogin.submit(
                username: username.trimmingCharacters(in: .whitespaces), password: password)
            var session = DYIdentityStore.load()
            session.mode = .signedIn
            session.cookies = cookies
            session.nickname = session.nickname.isEmpty ? username : session.nickname
            session.uid = cookies["DedeUserID"] ?? session.uid
            DYIdentityStore.save(session)
            password = ""
            message = "登录成功"
            onDone()
        } catch {
            failed = true
            message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
