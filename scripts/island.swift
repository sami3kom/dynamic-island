// Usage: swift scripts/island.swift expand|collapse
import Foundation
let cmd = CommandLine.arguments.dropFirst().first ?? "expand"
DistributedNotificationCenter.default().postNotificationName(
    .init("dynamicisland.debug.\(cmd)"), object: nil, userInfo: nil, deliverImmediately: true)
