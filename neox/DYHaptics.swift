//
//  DYHaptics.swift
//  触觉反馈只有一个出口：档位由「事件」决定，不散落在各个按钮里。
//
//  为什么收一层：同一件事（比如"选中了一条"）在三个页面里手写三种 FeedbackGenerator，
//  力道就会不一致 —— 用户能感觉到"这两个 tab 的震动不一样"，说不上来但不舒服。
//  这里按语义分档：轻（划过/切换）、中（选中/开关）、重（删除/负反馈）、通知（成功/失败）。
//
//  关掉的口子：设置里 `neox_haptics_v1`（给讨厌震动的用户，也留给低电量场景）。
//  判据：scripts/test_interaction_kit.py（要求：单一出口、被真实调用、可关闭）。
//

import UIKit

enum DYHaptics {
    /// 一档一件事 —— 别再加第五档，档位多了就分不清了
    enum Event {
        /// 划过、翻页、轻点选中
        case selection
        /// 开关、点赞、收藏这类"落定"的动作
        case impact
        /// 删除、不感兴趣、出错前的提醒
        case warn
        /// 成功收尾（发送完成、保存成功）
        case success
    }

    /// 用户开关（设置 → 功能中心 → 触觉反馈）
    static let storageKey = "neox_haptics_v1"

    static var isEnabled: Bool {
        get {
            if let v = UserDefaults.standard.object(forKey: storageKey) as? Bool { return v }
            return true          // 默认开：触觉是"确认感"的主要来源
        }
        set { UserDefaults.standard.set(newValue, forKey: storageKey) }
    }

    /// 提前把发动机预热好，第一次点击才不会有一帧的延迟（感知延迟）
    static func prepare() {
        guard isEnabled else { return }
        switch UIDevice.current.userInterfaceIdiom {
        case .phone: break
        default: break
        }
        UIImpactFeedbackGenerator(style: .light).prepare()
        UISelectionFeedbackGenerator().prepare()
    }

    static func play(_ event: Event) {
        guard isEnabled else { return }
        switch event {
        case .selection:
            UISelectionFeedbackGenerator().selectionChanged()
        case .impact:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .warn:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .success:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}
