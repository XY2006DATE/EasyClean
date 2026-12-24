//
//  EasyCleanApp.swift
//  EasyClean
//
//  Created by 徐宇 on 2026/12/24.
//

import SwiftUI

@main
struct EasyCleanApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("EasyClean", id: "main") {
            ContentView()
                .environment(model)
        }
        .defaultSize(width: 960, height: 640)
        .commands {
            CommandGroup(after: .newItem) {
                Button("重新扫描全部") { model.scanAll() }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}
