import Foundation

enum BuildChannel: String, Codable, Sendable {
    case release
    case local
}

struct BuildInfo: Equatable, Sendable {
    let version: String
    let build: Int
    let channel: BuildChannel
    let commit: String
    let branch: String
    let dirtyAtBuild: Bool
    let sourceRepo: String?

    var shortCommit: String {
        commit.isEmpty ? "" : String(commit.prefix(7))
    }

    var displayVersion: String {
        build > 0 ? "\(version) (\(build))" : version
    }

    static let current: BuildInfo = {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = (info["CFBundleShortVersionString"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "0.2.0"
        let build = Int((info["CFBundleVersion"] as? String) ?? "") ?? 0
        let rawChannel = (info["FridayBuildChannel"] as? String)?.lowercased()
        let channel: BuildChannel = rawChannel == "release" ? .release : .local
        let commit = (info["FridayBuildCommit"] as? String) ?? ""
        let branch = (info["FridayBuildBranch"] as? String) ?? ""
        let dirtyAtBuild = (info["FridayBuildDirty"] as? Bool) ?? false
        let plistRepo = (info["FridaySourceRepo"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let sourceRepo: String? = channel == .local ? (plistRepo ?? detectCheckoutRoot()) : nil
        return BuildInfo(
            version: version,
            build: build,
            channel: channel,
            commit: commit,
            branch: branch,
            dirtyAtBuild: dirtyAtBuild,
            sourceRepo: sourceRepo
        )
    }()

    static func detectCheckoutRoot(startingAt start: URL = Bundle.main.bundleURL) -> String? {
        let fm = FileManager.default
        var candidates = [start.standardizedFileURL]
        if let exec = Bundle.main.executableURL?.standardizedFileURL {
            candidates.append(exec.deletingLastPathComponent())
        }
        candidates.append(URL(fileURLWithPath: fm.currentDirectoryPath))
        for seed in candidates {
            var dir = seed
            for _ in 0..<8 {
                let gitDir = dir.appendingPathComponent(".git").path
                let pkg = dir.appendingPathComponent("Package.swift").path
                if fm.fileExists(atPath: gitDir), fm.fileExists(atPath: pkg) {
                    return dir.path
                }
                let parent = dir.deletingLastPathComponent()
                if parent.path == dir.path { break }
                dir = parent
            }
        }
        return nil
    }
}

struct ReleaseManifest: Codable, Equatable, Sendable {
    let version: String
    let build: Int
    let commit: String
    let shortCommit: String
    let publishedAt: String
    let url: String
    let sha256: String
    let size: Int64
    let minMacOS: String
    let notes: [String]

    func isNewer(than current: BuildInfo) -> Bool {
        if build > current.build { return true }
        if build < current.build { return false }
        return version.compare(current.version, options: .numeric) == .orderedDescending
    }
}

struct CommitSummary: Identifiable, Equatable, Sendable {
    var id: String { sha }
    let sha: String
    let subject: String
}

enum MergePreview: Equatable, Sendable {
    case upToDate
    case clean
    case conflicts([String])
    case unknown(String)
}

struct LocalRepoStatus: Equatable, Sendable {
    let repoPath: String
    let branch: String
    let upstreamLabel: String
    let upstreamRef: String
    let headCommit: String
    let upstreamCommit: String
    let behindCount: Int
    let aheadCount: Int
    let dirtyFiles: [String]
    let upstreamCommits: [CommitSummary]
    let localCommits: [CommitSummary]
    let mergePreview: MergePreview
    let openPRNumber: Int?
    let openPRURL: String?
    let builtCommitDiffers: Bool

    var hasLocalChanges: Bool { aheadCount > 0 || !dirtyFiles.isEmpty }
    var needsMerge: Bool { behindCount > 0 }
}

struct MergeOutcome: Equatable, Sendable {
    let branch: String
    let createdBranch: Bool
    let stashedAndRestored: Bool
    let stashConflict: Bool
    let mergedCommit: String
}

enum CLAStatus: Equatable, Sendable {
    case unknown
    case checking
    case exempt(String)
    case signed(username: String, prNumber: Int?, signedAt: String?)
    case notSigned(username: String, openPRNumber: Int?, openPRURL: String?)
    case error(String)
}

struct ProcessResult: Sendable {
    let status: Int32
    let stdout: String
    let stderr: String
    var succeeded: Bool { status == 0 }
}
