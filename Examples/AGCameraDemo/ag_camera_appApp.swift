//
//  ag_camera_appApp.swift
//  ag-camera-app
//
//  Created by Alex Giatrakis on 31/10/25.
//

import SwiftUI

@main
struct ag_camera_appApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    NavigationLink("1. Built-in controls", destination: BuiltInCameraExample())
                    NavigationLink("2. Custom controls and errors", destination: CustomCameraExample())
                    NavigationLink("3. Video limits and cancellation", destination: LimitedVideoExample())
                    NavigationLink("Advanced demo and settings", destination: ContentView())
                }
                .navigationTitle("AGCamera examples")
            }
        }
    }
}
