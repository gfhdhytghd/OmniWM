// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

@main
enum OmniWMCtlMain {
    static func main() async {
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "hyprv" {
            let name = args[2]
            guard ["term", "hub", "calendar", "battery", "overview"].contains(name) else { exit(64) }
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("app.hyprv.action"), object: name, userInfo: nil, deliverImmediately: true
            )
            return
        }
        exit(await CLIRuntime.run(arguments: CommandLine.arguments))
    }
}
