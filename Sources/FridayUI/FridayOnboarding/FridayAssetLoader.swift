import AppKit
import AVFoundation
import CoreText
import FridayChat
import SwiftUI

public enum FridayPaperPalette {
    public static let warmHighlight = EyeColor.amber.color
    public static let successGreen = IslandTheme.Colors.accentSuccess
    public static let panelFill = Color(red: 0.045, green: 0.048, blue: 0.060).opacity(0.94)
    public static let panelBorder = Color.white.opacity(0.14)
}

@MainActor
public final class FridayAssetLoader {
    public static let shared = FridayAssetLoader()

    private let externalPath: String?
    private let appBundle: Bundle?
    private var imageCache: [String: NSImage] = [:]
    private var audioPlayer: AVAudioPlayer?
    private var musicPlayer: AVAudioPlayer?

    public init() {
        let envPath = ProcessInfo.processInfo.environment["FRIDAY_RESOURCES_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let envPath, !envPath.isEmpty {
            self.externalPath = envPath
            self.appBundle = Bundle(path: envPath)
        } else {
            self.externalPath = nil
            self.appBundle = Bundle.main
        }
        registerFontsIfAvailable()
    }

    public var resourcesDirectory: URL {
        if let externalPath {
            let candidate = URL(fileURLWithPath: externalPath)
            let contentsRes = candidate.appendingPathComponent("Contents/Resources")
            if FileManager.default.fileExists(atPath: contentsRes.path) {
                return contentsRes
            }
            return candidate
        }
        if let bundled = Bundle.main.resourceURL {
            return bundled
        }
        let installed = URL(fileURLWithPath: "/Applications/Friday.app/Contents/Resources")
        if FileManager.default.fileExists(atPath: installed.path) {
            return installed
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }

    private func registerFontsIfAvailable() {
        let names = [
            "Doto-latin.woff2",
            "FridayDraw-PatrickHand.ttf",
            "FridayDraw-Barlow-Regular.ttf",
            "FridayDraw-Barlow-Medium.ttf",
            "FridayDraw-Barlow-SemiBold.ttf",
        ]
        for name in names {
            let url = resourcesDirectory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    public func image(named name: String) -> NSImage? {
        if let cached = imageCache[name] { return cached }
        if let img = appBundle?.image(forResource: name) {
            imageCache[name] = img
            return img
        }
        let fileURL = resourcesDirectory.appendingPathComponent(name)
        if let img = NSImage(contentsOf: fileURL) {
            imageCache[name] = img
            return img
        }
        return nil
    }

    public func resourceURL(named fileName: String) -> URL? {
        let url = resourcesDirectory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func playSound(_ fileName: String, volume: Float = 0.65) {
        guard let url = resourceURL(named: fileName),
              let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.volume = volume
        player.prepareToPlay()
        player.play()
        audioPlayer = player
    }

    public func setTourMusicPlaying(_ playing: Bool) {
        if !playing {
            musicPlayer?.stop()
            return
        }
        if let player = musicPlayer {
            if !player.isPlaying { player.play() }
            return
        }
        guard let url = resourceURL(named: "ff.m4a"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.numberOfLoops = -1
        player.volume = 0.18
        player.prepareToPlay()
        player.play()
        musicPlayer = player
    }

    public func stopAllAudio() {
        audioPlayer?.stop()
        audioPlayer = nil
        musicPlayer?.stop()
        musicPlayer = nil
    }
}
