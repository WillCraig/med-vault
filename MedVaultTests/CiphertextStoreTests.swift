// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import XCTest

@testable import MedVault

// MARK: - Helpers

private final class FixedKeyProvider: RecordKeyMaterialProviding {
    let keyID: UUID
    let box: DataEncryptionKeyBox

    init(keyID: UUID = UUID(), dek: Data) throws {
        self.keyID = keyID
        self.box = DataEncryptionKeyBox()
        try box.store(dek)
    }

    func recordKeyMaterial() throws -> VaultRecordKeyMaterial {
        guard box.isAvailable else { throw VaultError.vaultLocked }
        return VaultRecordKeyMaterial(keyID: keyID, dekBox: box)
    }
}

private func makeBox(_ dek: Data) throws -> DataEncryptionKeyBox {
    let box = DataEncryptionKeyBox()
    try box.store(dek)
    return box
}

private func withTempDirectory(_ body: (URL) throws -> Void) rethrows {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("MedVaultStoreTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try body(dir)
}

// MARK: - RecordSealer unit tests (SPEC §3)

final class RecordSealerTests: XCTestCase {
    private let dek = Data((0..<32).map { UInt8($0 * 5 + 3) })
    private let otherDEK = Data((0..<32).map { UInt8(truncatingIfNeeded: $0 * 11 + 7) })
    private let keyID = UUID()
    private let recordID = UUID()

    func testSealOpenRoundTrip() throws {
        let box = try makeBox(dek)
        let sealer = RecordSealer(keyID: keyID)
        let plaintext = Data("synthetic-record-bytes".utf8)
        let sealed = try sealer.seal(
            plaintext: plaintext, kind: .medication,
            recordID: recordID, schemaVersion: 1, dekBox: box
        )
        XCTAssertEqual(sealed.nonce.count, RecordSealer.nonceByteCount)
        XCTAssertEqual(sealed.ciphertext.count, plaintext.count + RecordSealer.tagByteCount)
        let opened = try sealer.open(
            payload: sealed, kind: .medication,
            recordID: recordID, schemaVersion: 1, dekBox: box
        )
        XCTAssertEqual(opened, plaintext)
    }

    func testFreshNoncePerEncryption() throws {
        let box = try makeBox(dek)
        let sealer = RecordSealer(keyID: keyID)
        let plaintext = Data("same-input".utf8)
        let first = try sealer.seal(plaintext: plaintext, kind: .notes, recordID: recordID, schemaVersion: 1, dekBox: box)
        let second = try sealer.seal(plaintext: plaintext, kind: .notes, recordID: recordID, schemaVersion: 1, dekBox: box)
        XCTAssertNotEqual(first.nonce, second.nonce)
        XCTAssertNotEqual(first.ciphertext, second.ciphertext)
    }

    func testWrongDEKFails() throws {
        let sealer = RecordSealer(keyID: keyID)
        let sealed = try sealer.seal(
            plaintext: Data("x".utf8), kind: .course,
            recordID: recordID, schemaVersion: 1, dekBox: try makeBox(dek)
        )
        XCTAssertThrowsError(try sealer.open(
            payload: sealed, kind: .course,
            recordID: recordID, schemaVersion: 1, dekBox: try makeBox(otherDEK)
        )) { error in
            XCTAssertEqual(error as? StoreError, .decryptionFailed)
        }
    }

    func testTamperedNonceCiphertextAndTagFail() throws {
        let box = try makeBox(dek)
        let sealer = RecordSealer(keyID: keyID)
        let sealed = try sealer.seal(
            plaintext: Data("tamper-target".utf8), kind: .doseEvent,
            recordID: recordID, schemaVersion: 2, dekBox: box
        )

        var badNonce = [UInt8](sealed.nonce)
        badNonce[0] ^= 0xFF
        XCTAssertThrowsError(try sealer.open(
            payload: SealedPayload(nonce: Data(badNonce), ciphertext: sealed.ciphertext),
            kind: .doseEvent, recordID: recordID, schemaVersion: 2, dekBox: box
        )) { XCTAssertEqual($0 as? StoreError, .decryptionFailed) }

        var badCiphertext = [UInt8](sealed.ciphertext)
        badCiphertext[0] ^= 0xFF
        XCTAssertThrowsError(try sealer.open(
            payload: SealedPayload(nonce: sealed.nonce, ciphertext: Data(badCiphertext)),
            kind: .doseEvent, recordID: recordID, schemaVersion: 2, dekBox: box
        )) { XCTAssertEqual($0 as? StoreError, .decryptionFailed) }

        var badTag = [UInt8](sealed.ciphertext)
        badTag[badTag.count - 1] ^= 0xFF
        XCTAssertThrowsError(try sealer.open(
            payload: SealedPayload(nonce: sealed.nonce, ciphertext: Data(badTag)),
            kind: .doseEvent, recordID: recordID, schemaVersion: 2, dekBox: box
        )) { XCTAssertEqual($0 as? StoreError, .decryptionFailed) }
    }

    func testAADContextMismatchFails() throws {
        let box = try makeBox(dek)
        let sealer = RecordSealer(keyID: keyID)
        let sealed = try sealer.seal(
            plaintext: Data("bound".utf8), kind: .medication,
            recordID: recordID, schemaVersion: 1, dekBox: box
        )
        func expectFailure(_ label: String, _ body: () throws -> Data) {
            XCTAssertThrowsError(try body(), label) { error in
                XCTAssertEqual(error as? StoreError, .decryptionFailed, label)
            }
        }
        expectFailure("kind") {
            try sealer.open(payload: sealed, kind: .notes, recordID: recordID, schemaVersion: 1, dekBox: box)
        }
        expectFailure("recordUUID") {
            try sealer.open(payload: sealed, kind: .medication, recordID: UUID(), schemaVersion: 1, dekBox: box)
        }
        expectFailure("schemaVersion") {
            try sealer.open(payload: sealed, kind: .medication, recordID: recordID, schemaVersion: 0, dekBox: box)
        }
        expectFailure("keyID") {
            try RecordSealer(keyID: UUID()).open(payload: sealed, kind: .medication, recordID: recordID, schemaVersion: 1, dekBox: box)
        }
    }

    func testLockedBoxThrowsVaultLocked() {
        let sealer = RecordSealer(keyID: keyID)
        let emptyBox = DataEncryptionKeyBox()
        XCTAssertThrowsError(try sealer.seal(
            plaintext: Data("x".utf8), kind: .medication,
            recordID: recordID, schemaVersion: 1, dekBox: emptyBox
        )) { XCTAssertEqual($0 as? StoreError, .vaultLocked) }
    }

    func testAADFormatV1GoldenBytes() {
        // Independently built expectation: each component as UInt32BE
        // length + UTF-8 bytes, in the documented order.
        let components = [
            "com.willcraig.medvault.record",
            "v1",
            "medication",
            recordID.uuidString,
            "1",
            keyID.uuidString,
        ]
        var expected = Data()
        for component in components {
            var length = UInt32(component.utf8.count).bigEndian
            withUnsafeBytes(of: &length) { expected.append(contentsOf: $0) }
            expected.append(contentsOf: component.utf8)
        }
        XCTAssertEqual(
            RecordSealer.aad(kind: .medication, recordID: recordID, schemaVersion: 1, keyID: keyID),
            expected
        )
    }
}

// MARK: - CiphertextStore functional tests

@MainActor
final class CiphertextStoreTests: XCTestCase {
    private let dek = Data((0..<32).map { UInt8($0 * 5 + 3) })

    func testPutGetRoundTripAndUpsert() throws {
        try withTempDirectory { dir in
            let provider = try FixedKeyProvider(dek: dek)
            let store = try CiphertextStore(directory: dir, keyMaterialProvider: provider)
            let id = UUID()

            try store.put(plaintext: Data("v1-bytes".utf8), kind: .medication, recordID: id, schemaVersion: 1)
            var result = try store.plaintext(recordID: id)
            XCTAssertEqual(result.kind, .medication)
            XCTAssertEqual(result.data, Data("v1-bytes".utf8))

            try store.put(plaintext: Data("v2-bytes".utf8), kind: .medication, recordID: id, schemaVersion: 2)
            result = try store.plaintext(recordID: id)
            XCTAssertEqual(result.data, Data("v2-bytes".utf8))
            XCTAssertEqual(try store.recordIDs(), [id])
        }
    }

    func testDeleteAndRecordNotFound() throws {
        try withTempDirectory { dir in
            let provider = try FixedKeyProvider(dek: dek)
            let store = try CiphertextStore(directory: dir, keyMaterialProvider: provider)
            let id = UUID()

            XCTAssertThrowsError(try store.plaintext(recordID: id)) {
                XCTAssertEqual($0 as? StoreError, .recordNotFound)
            }
            try store.put(plaintext: Data("gone-soon".utf8), kind: .course, recordID: id, schemaVersion: 1)
            try store.delete(recordID: id)
            XCTAssertThrowsError(try store.plaintext(recordID: id)) {
                XCTAssertEqual($0 as? StoreError, .recordNotFound)
            }
            XCTAssertThrowsError(try store.delete(recordID: id)) {
                XCTAssertEqual($0 as? StoreError, .recordNotFound)
            }
        }
    }

    func testRecordIDsFilterByKind() throws {
        try withTempDirectory { dir in
            let provider = try FixedKeyProvider(dek: dek)
            let store = try CiphertextStore(directory: dir, keyMaterialProvider: provider)
            let medID = UUID()
            let eventID = UUID()
            try store.put(plaintext: Data("a".utf8), kind: .medication, recordID: medID, schemaVersion: 1)
            try store.put(plaintext: Data("b".utf8), kind: .doseEvent, recordID: eventID, schemaVersion: 1)

            XCTAssertEqual(Set(try store.recordIDs()), Set([medID, eventID]))
            XCTAssertEqual(try store.recordIDs(kind: .medication), [medID])
            XCTAssertEqual(try store.recordIDs(kind: .doseEvent), [eventID])
            XCTAssertEqual(try store.recordIDs(kind: .notes), [])
        }
    }

    func testUnknownStoredKindThrows() throws {
        try withTempDirectory { dir in
            let provider = try FixedKeyProvider(dek: dek)
            let store = try CiphertextStore(directory: dir, keyMaterialProvider: provider)
            let id = UUID()
            store.context.insert(SealedRecord(
                recordID: id, kindRaw: "bogus-kind", schemaVersion: 1,
                keyID: provider.keyID,
                nonce: Data(repeating: 0, count: 12),
                ciphertext: Data(repeating: 0, count: 20)
            ))
            try store.context.save()
            XCTAssertThrowsError(try store.plaintext(recordID: id)) {
                XCTAssertEqual($0 as? StoreError, .unknownRecordKind)
            }
        }
    }

    func testLockedProviderRefusesReadAndWrite() throws {
        try withTempDirectory { dir in
            let provider = try FixedKeyProvider(dek: dek)
            let store = try CiphertextStore(directory: dir, keyMaterialProvider: provider)
            let id = UUID()
            try store.put(plaintext: Data("secret".utf8), kind: .notes, recordID: id, schemaVersion: 1)

            provider.box.wipe()
            XCTAssertThrowsError(try store.plaintext(recordID: id)) {
                XCTAssertEqual($0 as? StoreError, .vaultLocked)
            }
            XCTAssertThrowsError(try store.put(
                plaintext: Data("nope".utf8), kind: .notes, recordID: id, schemaVersion: 1
            )) {
                XCTAssertEqual($0 as? StoreError, .vaultLocked)
            }
        }
    }

    func testVaultSessionIntegrationLockBlocksStore() throws {
        try withTempDirectory { dir in
            let wrapper = FakeDEKWrapping()
            let storeBacking = InMemoryWrappedDEKStore()
            let session = VaultSession(
                wrapper: wrapper,
                store: storeBacking,
                passcodeChecker: StubPasscodeChecker(),
                dekGenerator: FixedDEKGenerator(dek: dek)
            )
            try session.performCreateVault()

            let store = try CiphertextStore(directory: dir, keyMaterialProvider: session)
            let id = UUID()
            try store.put(plaintext: Data("integrated".utf8), kind: .medication, recordID: id, schemaVersion: 1)
            XCTAssertEqual(try store.plaintext(recordID: id).data, Data("integrated".utf8))

            session.lock()
            XCTAssertThrowsError(try store.plaintext(recordID: id)) {
                XCTAssertEqual($0 as? StoreError, .vaultLocked)
            }

            try session.performUnlock(authenticationContext: nil)
            XCTAssertEqual(try store.plaintext(recordID: id).data, Data("integrated".utf8))
        }
    }

    func testStorePersistsAcrossReopen() throws {
        try withTempDirectory { dir in
            let provider = try FixedKeyProvider(dek: dek)
            let id = UUID()
            do {
                let store = try CiphertextStore(directory: dir, keyMaterialProvider: provider)
                try store.put(plaintext: Data("durable".utf8), kind: .scheduleRevision, recordID: id, schemaVersion: 3)
            }
            let reopened = try CiphertextStore(directory: dir, keyMaterialProvider: provider)
            let result = try reopened.plaintext(recordID: id)
            XCTAssertEqual(result.kind, .scheduleRevision)
            XCTAssertEqual(result.data, Data("durable".utf8))
        }
    }
}
