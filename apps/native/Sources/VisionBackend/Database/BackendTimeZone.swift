extension BackendDatabase {
    /// The Mac moved to another time zone while the app is open. The connection opens again with
    /// the new zone on its next use, which also drops the answers the response caches keep. A
    /// suspended database stays closed: its next `resume` brings the zone.
    public func changeTimeZone(_ timeZone: String) {
        guard timeZone != timeZoneIdentifier, let path = filePath, (try? run { _ in }) != nil else { return }
        resume(databasePath: path, attachmentsDirectory: attachmentsDirectory, timeZone: timeZone)
    }
}
