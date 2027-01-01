import Foundation

extension AppModel {
    /// Builds canonical tracks from closed slices when stop() never finished that track.
    /// A playable microphone file does not skip system slices that are still on disk.
    func assembleMeetingChunksIfCanonicalMissing(recordID: UUID) async -> Bool {
        let urls = meetingRepository.recordingURLs(for: recordID)
        guard let record = meetingRecords.first(where: { $0.id == recordID }) else {
            return false
        }
        let recordsMicrophone = record.resolvedCaptureMode.recordsMicrophone
        let microphoneReady = recordsMicrophone
            ? await MeetingAudioAssembler.playableDuration(at: urls.microphone) != nil
            : true
        let systemCAFReady = await MeetingAudioAssembler.playableDuration(at: urls.system) != nil
        let systemM4AReady = await MeetingAudioAssembler.playableDuration(at: urls.systemCompressed) != nil
        let systemReady = systemCAFReady || systemM4AReady
        let plan = MeetingCanonicalAssembly.plan(
            microphoneReady: microphoneReady,
            systemReady: systemReady
        )
        if !plan.assembleMicrophone && !plan.assembleSystem {
            return recordsMicrophone ? microphoneReady : systemReady
        }
        let directory = urls.microphone.deletingLastPathComponent()
        let fileNames = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let merged = MeetingAudioChunkFile.mergedChunks(
            stored: record.audioChunks,
            discovered: MeetingAudioChunkFile.discoveredChunks(meetingID: recordID, fileNames: fileNames)
        )
        let playable = await recoverableChunkFiles(merged, directory: directory)
        let microphone = plan.assembleMicrophone
            ? playable.filter { $0.chunk.kind == .microphone }
            : []
        let system = plan.assembleSystem
            ? playable.filter { $0.chunk.kind == .system }
            : []
        guard !microphone.isEmpty || !system.isEmpty else {
            return recordsMicrophone ? microphoneReady : systemReady
        }

        let assembledDuration = await assembleTrack(microphone, at: urls.microphone)
        let assembledSystem = await assembleTrack(system, at: urls.system)
        let assembledSystemName = assembledSystem == nil ? nil : urls.system.lastPathComponent
        var consumedNames = Set<String>()
        if assembledDuration != nil {
            consumedNames.formUnion(microphone.map(\.url.lastPathComponent))
        }
        if assembledSystem != nil {
            consumedNames.formUnion(system.map(\.url.lastPathComponent))
        }
        guard let index = meetingRecords.firstIndex(where: { $0.id == recordID }) else {
            return recordsMicrophone
                ? await MeetingAudioAssembler.playableDuration(at: urls.microphone) != nil
                : systemReady
        }
        applyRecoveredTracks(
            at: index,
            microphoneName: urls.microphone.lastPathComponent,
            assembledDuration: assembledDuration,
            assembledSystemName: assembledSystemName,
            systemDuration: recordsMicrophone ? nil : system.reduce(0) { $0 + $1.chunk.duration }
        )
        if !consumedNames.isEmpty {
            removeConsumedChunks(consumedNames, at: index, directory: directory)
        }
        if recordsMicrophone {
            return await MeetingAudioAssembler.playableDuration(at: urls.microphone) != nil
        }
        if await MeetingAudioAssembler.playableDuration(at: urls.system) != nil {
            return true
        }
        return await MeetingAudioAssembler.playableDuration(at: urls.systemCompressed) != nil
    }

    private func applyRecoveredTracks(
        at index: Int, microphoneName: String, assembledDuration: TimeInterval?,
        assembledSystemName: String?, systemDuration: TimeInterval?
    ) {
        if let assembledDuration, assembledDuration > 0 {
            meetingRecords[index].microphoneAudioFileName = microphoneName
            meetingRecords[index].duration = max(meetingRecords[index].duration, assembledDuration)
        }
        if let assembledSystemName {
            meetingRecords[index].systemAudioFileName = assembledSystemName
            if meetingRecords[index].captureMode == nil {
                meetingRecords[index].captureMode = .dual
            }
            if let systemDuration {
                meetingRecords[index].duration = max(
                    meetingRecords[index].duration,
                    systemDuration
                )
            }
        }
    }

    private func removeConsumedChunks(_ names: Set<String>, at index: Int, directory: URL) {
        for name in names {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
        meetingRecords[index].audioChunks.removeAll { names.contains($0.fileName) }
        persistMeeting(meetingRecords[index])
    }

    private func assembleTrack(_ files: [(chunk: MeetingAudioChunk, url: URL)], at url: URL) async -> TimeInterval? {
        guard !files.isEmpty,
              let duration = try? await MeetingAudioAssembler.concatenate(urls: files.map(\.url), outputURL: url),
              await MeetingAudioAssembler.playableDuration(at: url) != nil else { return nil }
        return max(duration, files.reduce(0) { $0 + $1.chunk.duration })
    }

    func recoverInterruptedMeetingAudio() async {
        let snapshot = meetingRecords.map { record in
            (id: record.id, interrupted: record.interruptedRecording == true)
        }
        for item in snapshot {
            let ready = await assembleMeetingChunksIfCanonicalMissing(recordID: item.id)
            guard item.interrupted, ready else { continue }
            guard let index = meetingRecords.firstIndex(where: { $0.id == item.id }) else { continue }
            let duration = meetingRecords[index].duration
            meetingRecords[index].status = .failed
            meetingRecords[index].interruptedRecording = true
            meetingRecords[index].errorMessage =
                "录音未正常结束，已保留约 \(MeetingRecordingStyle.formatDuration(duration))。可以手动继续处理，不会自动开始转写。"
            persistMeeting(meetingRecords[index])
            noteMeetingRecordingIncomplete(meetingRecords[index])
        }
    }

    private func recoverableChunkFiles(
        _ chunks: [MeetingAudioChunk],
        directory: URL
    ) async -> [(chunk: MeetingAudioChunk, url: URL)] {
        var kept: [(MeetingAudioChunk, URL)] = []
        for chunk in chunks where MeetingAudioChunkFile.isChunkFileName(chunk.fileName) {
            let url = directory.appendingPathComponent(chunk.fileName)
            guard MeetingAudioMixer.isReadyAudioFile(at: url) else { continue }
            if chunk.closed {
                kept.append((chunk, url))
            } else if await MeetingAudioAssembler.playableDuration(at: url) != nil {
                kept.append((chunk, url))
            }
        }
        return kept
    }
}
