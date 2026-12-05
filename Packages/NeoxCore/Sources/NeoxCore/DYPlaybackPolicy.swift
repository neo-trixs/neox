import Foundation

public enum DDPlaybackPauseReason: Equatable {
    case inactive
    case background
    case cover
}

public enum DYBoostTiming {
    public static let holdSeconds: Double = 0.3
}

public enum DDLaunch {
    public static let t0 = Date()
}

/// 调试：播放状态写进 Documents/ddlog.txt，真机上用 devicectl copy 拉回来看
public enum DYResumePolicy {
    public static func shouldResumeAfterBackground(userPaused: Bool) -> Bool { !userPaused }
}
