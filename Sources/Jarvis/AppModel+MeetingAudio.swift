import Foundation

extension AppModel {
    /// The mixed recording was written over the one that was there before. Anyone already
    /// showing or playing that file has to be told, because its path never changes.
    func markMeetingAudioRewritten(_ recordID: UUID) {
        meetingAudioRevisions[recordID, default: 0] += 1
    }

    /// What a file looks like right now, or nil when there is no such file. Used to tell a
    /// real rewrite from a mixing pass that had nothing to do.
    private func recordingIdentity(_ url: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date
        else { return nil }
        return "\(size.int64Value)-\(modified.timeIntervalSince1970)"
    }

    func prepareAudioForTranscription(
        _ record: MeetingRecord
    ) async throws -> (mixedURL: URL, systemAudioFileName: String?) {
        _ = await assembleMeetingChunksIfCanonicalMissing(recordID: record.id)
        let source = meetingRecords.first { $0.id == record.id } ?? record
        let audioURL = try meetingRepository.audioURL(for: source)
        let microphoneURL = source.resolvedCaptureMode.recordsMicrophone
            ? try meetingRepository.microphoneAudioURL(for: source)
            : nil
        var systemAudioURL = try meetingRepository.systemAudioURL(for: source)
        var systemAudioFileName = source.systemAudioFileName
        let recordingURLs = meetingRepository.recordingURLs(for: source.id)

        if let currentSystemURL = systemAudioURL,
           currentSystemURL.pathExtension.lowercased() == "caf",
           MeetingAudioMixer.isReadyAudioFile(at: currentSystemURL)
        {
            do {
                try await MeetingAudioMixer.transcodeToM4A(
                    inputURL: currentSystemURL,
                    outputURL: recordingURLs.systemCompressed
                )
                systemAudioURL = recordingURLs.systemCompressed
                systemAudioFileName = recordingURLs.systemCompressed.lastPathComponent
                // Point the record at the m4a before deleting the caf, so a retry
                // does not look up a file that has already been removed.
                if let index = meetingRecords.firstIndex(where: { $0.id == source.id }) {
                    meetingRecords[index].systemAudioFileName = systemAudioFileName
                    persistMeeting(meetingRecords[index])
                }
                MeetingAudioMixer.removeFileIfExists(at: currentSystemURL)
            } catch {
                let before = recordingIdentity(audioURL)
                try await MeetingAudioMixer.makeMixedAudio(
                    microphoneURL: microphoneURL,
                    systemAudioURL: currentSystemURL,
                    outputURL: audioURL,
                    systemAudioDelay: source.resolvedSystemAudioStartOffset
                )
                if recordingIdentity(audioURL) != before {
                    markMeetingAudioRewritten(source.id)
                }
                return (audioURL, systemAudioFileName)
            }
        }

        let identityBefore = recordingIdentity(audioURL)
        try await MeetingAudioMixer.makeMixedAudio(
            microphoneURL: microphoneURL,
            systemAudioURL: systemAudioURL,
            outputURL: audioURL,
            systemAudioDelay: source.resolvedSystemAudioStartOffset
        )
        if recordingIdentity(audioURL) != identityBefore {
            markMeetingAudioRewritten(source.id)
        }
        MeetingAudioMixer.removeFileIfExists(at: recordingURLs.system)
        return (audioURL, systemAudioFileName)
    }

    func transcriptionTracks(
        for record: MeetingRecord,
        mixedURL: URL,
        systemAudioFileName: String?
    ) -> [MeetingTranscriptionTrack] {
        if record.resolvedCaptureMode == .system,
           let systemURL = readySystemAudioURL(
               recordID: record.id,
               preferredFileName: systemAudioFileName ?? record.systemAudioFileName
           )
        {
            return [
                MeetingTranscriptionTrack(
                    url: systemURL,
                    timeOffset: 0,
                    trackID: "system"
                )
            ]
        }
        let microphoneURL = (try? meetingRepository.microphoneAudioURL(for: record)) ?? mixedURL
        var tracks = [
            MeetingTranscriptionTrack(url: microphoneURL, timeOffset: 0, trackID: "mic")
        ]
        if record.resolvedCaptureMode == .dual,
           let systemURL = readySystemAudioURL(
               recordID: record.id,
               preferredFileName: systemAudioFileName ?? record.systemAudioFileName
           )
        {
            tracks.insert(
                MeetingTranscriptionTrack(
                    url: systemURL,
                    timeOffset: record.resolvedSystemAudioStartOffset,
                    trackID: "system"
                ),
                at: 0
            )
        }
        return tracks
    }

    /// Prefer the name just produced by transcode, then the compressed m4a, then the caf.
    private func readySystemAudioURL(recordID: UUID, preferredFileName: String?) -> URL? {
        let urls = meetingRepository.recordingURLs(for: recordID)
        var candidates: [URL] = []
        if let preferredFileName {
            let preferred = meetingRepository.recordingsDirectoryURL
                .appendingPathComponent(preferredFileName, isDirectory: false)
            candidates.append(preferred)
        }
        candidates.append(urls.systemCompressed)
        candidates.append(urls.system)
        var seen = Set<String>()
        for url in candidates where seen.insert(url.path).inserted {
            if MeetingAudioMixer.isReadyAudioFile(at: url) {
                return url
            }
        }
        return nil
    }
}
