import AppKit
import Defaults

enum FeedbackSound: String, CaseIterable, Identifiable, Defaults.Serializable {
  case none
  // Bundled with Maccy.
  case knock, write
  // macOS system sounds.
  case tink, pop, glass, ping, purr, morse, bottle, frog, submarine, hero, funk, basso

  var id: Self { self }

  var title: String {
    NSLocalizedString("Sound.\(rawValue)", tableName: "QueueSettings", comment: "")
  }

  var sound: NSSound? {
    switch self {
    case .none:
      return nil
    case .knock:
      return .knock
    case .write:
      return .write
    default:
      return NSSound(named: rawValue.capitalized)
    }
  }

  // Stop first so that quick repeats restart the sound.
  func play() {
    let sound = sound
    sound?.stop()
    sound?.play()
  }
}
