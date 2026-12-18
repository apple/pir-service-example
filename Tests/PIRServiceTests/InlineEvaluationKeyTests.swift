// Copyright 2026 Apple Inc. and the Swift Homomorphic Encryption project authors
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
import HomomorphicEncryption
import HomomorphicEncryptionProtobuf
import Hummingbird
import HummingbirdTesting
@testable import PIRService
@testable import PIRServiceTesting
import PrivateInformationRetrieval
import PrivateInformationRetrievalProtobuf
import Testing
import Util

struct InlineEvaluationKeyTests {
    typealias Client = MulPirClient<Bfv<UInt32>>

    @Test
    func batchSharingOneInlineKey() async throws {
        let usecaseStore = UsecaseStore()
        try await usecaseStore.set(name: "test", usecase: ExampleUsecase.repeatedShardConfig)
        let app = try await buildApplication(usecaseStore: usecaseStore)
        try await app.test(.live) { client in // swiftlint:disable:this closure_body_length
            var pirClient = PIRClient<Client>(connection: client)
            let keyStatus = try await pirClient.fetchKeyStatus(for: "test")
            let configuration = try #require(pirClient.configCache["test"])
            let config = configuration.config

            let context = try Context<Client.Scheme>(encryptionParameters: config.encryptionParameters.native())
            let secretKey = try context.generateSecretKey()
            let metadata = Apple_SwiftHomomorphicEncryption_Api_Shared_V1_EvaluationKeyMetadata.with { metadata in
                metadata.timestamp = UInt64(Date.now.timeIntervalSince1970)
                metadata.identifier = config.evaluationKeyConfigHash
            }
            let evaluationKey = try Apple_SwiftHomomorphicEncryption_Api_Shared_V1_EvaluationKey.with { key in
                key.metadata = metadata
                key.evaluationKey = try context
                    .generateEvaluationKey(config: keyStatus.keyConfig.native(), using: secretKey)
                    .serialize()
                    .proto()
            }

            // Two keywords in different shards, as when one lookup needs two shards.
            let first = KeywordValuePair.Keyword("23".utf8)
            let firstShard = try config.shardIndex(for: first)
            let second = try #require(try (0..<100)
                .map { KeywordValuePair.Keyword(String($0).utf8) }
                .first { try config.shardIndex(for: $0) != firstShard })
            let keywords = [first, second]

            let keywordClients = try keywords.map { keyword in
                let shardConfig = try config.shardConfig(shardIndex: config.shardIndex(for: keyword))
                return try KeywordPirClient<Client>(
                    keywordParameter: config.keywordPirParams.nativeWithSymmetricPirClientConfig(),
                    pirParameter: shardConfig.native(
                        batchSize: Int(config.batchSize),
                        evaluationKeyConfig: EvaluationKeyConfig()),
                    context: context)
            }

            var requests = Apple_SwiftHomomorphicEncryption_Api_Pir_V1_Requests()
            for (index, (keyword, keywordClient)) in zip(keywords, keywordClients).enumerated() {
                let query = try keywordClient.generateQuery(at: keyword, using: secretKey)
                let pirRequest = try Apple_SwiftHomomorphicEncryption_Api_Pir_V1_PIRRequest.with { pirRequest in
                    pirRequest.shardIndex = try UInt32(config.shardIndex(for: keyword))
                    pirRequest.query = try query.proto()
                    pirRequest.evaluationKeyMetadata = metadata
                    pirRequest.configurationHash = configuration.configurationId
                    if index == 0 {
                        pirRequest.evaluationKey = evaluationKey
                    }
                }
                requests.requests.append(.with { request in
                    request.usecase = "test"
                    request.pirRequest = pirRequest
                })
            }

            let responses: Apple_SwiftHomomorphicEncryption_Api_Pir_V1_Responses = try await pirClient.post(
                path: "/queries",
                body: requests)

            let values = try zip(zip(keywords, keywordClients), responses.responses).map { pair, response in
                let (keyword, keywordClient) = pair
                return try keywordClient.decrypt(
                    response: response.pirResponse.native(context: context),
                    at: keyword,
                    using: secretKey)
            }

            #expect(values == keywords.map(Optional.init))
        }
    }
}
