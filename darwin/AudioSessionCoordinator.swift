#if os(iOS)
  import AVFoundation
  import Foundation

  /// 抽象 `AVAudioSession` 以便在单元测试中无硬件依赖地验证会话类别与激活策略。
  protocol NgaAudioSessionControlling: AnyObject {
    var category: AVAudioSession.Category { get }
    var categoryOptions: AVAudioSession.CategoryOptions { get }
    func setCategory(
      _ category: AVAudioSession.Category,
      mode: AVAudioSession.Mode,
      options: AVAudioSession.CategoryOptions
    ) throws
    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws
  }

  final class NgaSystemAudioSessionController: NgaAudioSessionControlling {
    private let session: AVAudioSession

    init(session: AVAudioSession = .sharedInstance()) {
      self.session = session
    }

    var category: AVAudioSession.Category {
      session.category
    }

    var categoryOptions: AVAudioSession.CategoryOptions {
      session.categoryOptions
    }

    func setCategory(
      _ category: AVAudioSession.Category,
      mode: AVAudioSession.Mode,
      options: AVAudioSession.CategoryOptions
    ) throws {
      try session.setCategory(category, mode: mode, options: options)
    }

    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
      try session.setActive(active, options: options)
    }
  }

  /// iOS 音视频全局音频会话协调器：
  /// - 统一协调 `PlayerPlugin`（音频）与 `NgaVideoPlayerPlugin`（视频）的 `AVAudioSession`；
  /// - 静音/混音视频（`mixWithOthers || volume <= 0`）绝不抢占 `.playback` 或打断后台音乐/NGA 音频；
  /// - 有声视频起播时申请 `.playback` 并在必要时暂停正在播放的 NGA 音频；
  /// - 无剩余有声实例时以 `.notifyOthersOnDeactivation` 归还后台音频；
  /// - 统一处理系统音频中断与耳机拔出（`.oldDeviceUnavailable`），仅恢复持有 `wantsPlay` 意图的视频实例。
  final class AudioSessionCoordinator: PlayerAudioSessionCoordinating {
    static let shared = AudioSessionCoordinator()

    struct VideoRegistration {
      var isPlaying: Bool
      var wantsPlay: Bool
      var isAudible: Bool
      var isInPictureInPicture: Bool
      let pauseForInterruption: () -> Void
      let pauseForRouteChange: () -> Void
      let resumeAfterInterruption: () -> Void
    }

    private let sessionController: NgaAudioSessionControlling
    private let notificationCenter: NotificationCenter
    private var observers: [NSObjectProtocol] = []

    private var audioIsActive = false
    private var audioPauseHandler: (() -> Void)?
    private var videos: [Int: VideoRegistration] = [:]
    private var interruptedVideoIds: Set<Int> = []
    private(set) var isPlaybackSessionActive = false

    init(
      sessionController: NgaAudioSessionControlling = NgaSystemAudioSessionController(),
      notificationCenter: NotificationCenter = .default
    ) {
      self.sessionController = sessionController
      self.notificationCenter = notificationCenter

      observers = [
        notificationCenter.addObserver(
          forName: AVAudioSession.interruptionNotification,
          object: nil,
          queue: .main
        ) { [weak self] notification in
          self?.handleInterruption(notification)
        },
        notificationCenter.addObserver(
          forName: AVAudioSession.routeChangeNotification,
          object: nil,
          queue: .main
        ) { [weak self] notification in
          self?.handleRouteChange(notification)
        },
      ]
    }

    deinit {
      for observer in observers {
        notificationCenter.removeObserver(observer)
      }
      observers.removeAll()
    }

    // MARK: - PlayerAudioSessionCoordinating (Audio)

    func audioPlayerDidStart(onPauseRequested: @escaping () -> Void) {
      audioIsActive = true
      audioPauseHandler = onPauseRequested
      activatePlaybackSessionIfNeeded()
    }

    func audioPlayerDidPause() {
      audioIsActive = false
      deactivateSessionIfIdle()
    }

    func audioPlayerDidStop() {
      audioIsActive = false
      audioPauseHandler = nil
      deactivateSessionIfIdle()
    }

    // MARK: - Video Coordination

    func updateVideoState(
      playerId: Int,
      isPlaying: Bool,
      wantsPlay: Bool,
      isAudible: Bool,
      isInPictureInPicture: Bool = false,
      pauseForInterruption: @escaping () -> Void,
      pauseForRouteChange: @escaping () -> Void,
      resumeAfterInterruption: @escaping () -> Void
    ) {
      videos[playerId] = VideoRegistration(
        isPlaying: isPlaying,
        wantsPlay: wantsPlay,
        isAudible: isAudible,
        isInPictureInPicture: isInPictureInPicture,
        pauseForInterruption: pauseForInterruption,
        pauseForRouteChange: pauseForRouteChange,
        resumeAfterInterruption: resumeAfterInterruption
      )

      if !wantsPlay {
        interruptedVideoIds.remove(playerId)
      }

      if ((wantsPlay || isPlaying) && isAudible) || isInPictureInPicture {
        if audioIsActive {
          audioIsActive = false
          audioPauseHandler?()
        }
        activatePlaybackSessionIfNeeded()
      } else {
        deactivateSessionIfIdle()
      }
    }

    /// 进入系统画中画前显式激活 `.playback` 会话（iOS 要求非空 `.playback` 会话方能启动 PiP）。
    func activateForPictureInPicture(playerId: Int) {
      if audioIsActive {
        audioIsActive = false
        audioPauseHandler?()
      }
      if var reg = videos[playerId] {
        reg.isInPictureInPicture = true
        videos[playerId] = reg
      }
      activatePlaybackSessionIfNeeded()
    }

    func unregisterVideo(playerId: Int) {
      videos.removeValue(forKey: playerId)
      interruptedVideoIds.remove(playerId)
      deactivateSessionIfIdle()
    }

    // MARK: - Session Activation / Deactivation

    private var hasActiveAudibleVideo: Bool {
      videos.values.contains {
        ($0.isAudible && ($0.wantsPlay || $0.isPlaying)) || $0.isInPictureInPicture
      }
    }

    private func activatePlaybackSessionIfNeeded() {
      if sessionController.category != .playback || !sessionController.categoryOptions.isEmpty {
        try? sessionController.setCategory(.playback, mode: .default, options: [])
      }
      if !isPlaybackSessionActive {
        try? sessionController.setActive(true, options: [])
        isPlaybackSessionActive = true
      }
    }

    private func deactivateSessionIfIdle() {
      guard !audioIsActive, !hasActiveAudibleVideo else { return }
      guard isPlaybackSessionActive else { return }
      isPlaybackSessionActive = false
      try? sessionController.setActive(false, options: [.notifyOthersOnDeactivation])
    }

    // MARK: - Interruption & Route Change Handling

    func handleInterruption(_ notification: Notification) {
      guard let info = notification.userInfo,
        let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
        let type = AVAudioSession.InterruptionType(rawValue: typeRaw)
      else {
        return
      }

      switch type {
      case .began:
        interruptedVideoIds.removeAll()
        for (playerId, registration) in videos where registration.wantsPlay {
          interruptedVideoIds.insert(playerId)
          registration.pauseForInterruption()
        }
        if isPlaybackSessionActive {
          isPlaybackSessionActive = false
        }
      case .ended:
        let optionsRaw = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
        let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
        let shouldResume = options.contains(.shouldResume)
        let idsToInspect = interruptedVideoIds
        interruptedVideoIds.removeAll()

        guard shouldResume else { return }
        if idsToInspect.contains(where: { id in
          guard let reg = videos[id] else { return false }
          return reg.wantsPlay && reg.isAudible
        }) {
          activatePlaybackSessionIfNeeded()
        }
        for id in idsToInspect {
          guard let reg = videos[id], reg.wantsPlay else { continue }
          reg.resumeAfterInterruption()
        }
      @unknown default:
        break
      }
    }

    func handleRouteChange(_ notification: Notification) {
      guard let info = notification.userInfo,
        let reasonRaw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
        let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw)
      else {
        return
      }

      guard reason == .oldDeviceUnavailable else { return }
      for (_, registration) in videos where registration.isAudible && registration.wantsPlay {
        registration.pauseForRouteChange()
      }
    }
  }
#endif
