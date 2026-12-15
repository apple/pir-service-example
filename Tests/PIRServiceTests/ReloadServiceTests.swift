// Copyright 2025-2026 Apple Inc. and the Swift Homomorphic Encryption project authors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation
import Logging
@testable import PIRService
import Testing

struct ReloadServiceTests {
    @Test
    func usecaseWithZeroVersionCountDoesNotStopReload() async throws {
        let usecaseStore = UsecaseStore()
        try await usecaseStore.set(name: "first", usecase: ExampleUsecase.ten)
        try await usecaseStore.set(name: "second", usecase: ExampleUsecase.ten)
        try await usecaseStore.set(name: "third", usecase: ExampleUsecase.ten)

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Setting `versionCount` to 0 removes a usecase, so no usecase files are needed.
        let config = """
        {
          "tokens": [],
          "usecases": [
            {"name": "first", "fileStem": "unused", "shardCount": 1, "versionCount": 0},
            {"name": "second", "fileStem": "unused", "shardCount": 1, "versionCount": 0}
          ]
        }
        """
        let configFile = tmpDir.appendingPathComponent("config.json")
        try Data(config.utf8).write(to: configFile)

        let reloadService = ReloadService(
            configFile: configFile,
            usecaseStore: usecaseStore,
            privacyPassState: try PrivacyPassState(),
            reportStore: ReportStore(),
            logger: Logger(label: "ReloadServiceTests"))
        try await reloadService.reloadConfiguration()

        // Usecases not mentioned in the configuration are left alone.
        #expect(await usecaseStore.allUsecaseNames == ["third"])
    }
}
