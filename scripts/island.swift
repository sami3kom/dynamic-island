// Usage: swift scripts/island.swift <command> [argument]
//   expand | collapse | peek | routepeek | volumehud | brightnesshud | page [next|prev|<card id>]
//   claude_answer allow|always|deny|terminal|next|<option label>   (press a button on a Claude prompt)
//   claude_sound done|needs                                      (play a Claude chime)
//   battery_plug | battery_unplug | battery_low | ...   (show a battery state)
//   battery_scenario <name>                             (run a fake transition through the real logic)
import Foundation
let args = Array(CommandLine.arguments.dropFirst())
let cmd = args.first ?? "expand"
DistributedNotificationCenter.default().postNotificationName(
    .init("dynamicisland.debug.\(cmd)"), object: args.count > 1 ? args[1] : nil, userInfo: nil, deliverImmediately: true)
