import Defaults
import Foundation

enum QueueEndCondition: String, CaseIterable, Identifiable, Defaults.Serializable {
  case manual
  case whenEmpty
  case emptyFor
  case idleFor

  var id: Self { self }

  var usesTimeout: Bool { self == .emptyFor || self == .idleFor }

  var title: String {
    NSLocalizedString("EndCondition.\(rawValue)", tableName: "QueueSettings", comment: "")
  }
}
