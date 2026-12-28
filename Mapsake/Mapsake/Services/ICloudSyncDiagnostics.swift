//
//  ICloudSyncDiagnostics.swift
//  Mapsake
//
//  Builds the explicit opt-in iCloud Sync feedback payload. This is intentionally exhaustive and
//  machine-readable: it combines the app/container identity, live CloudKit probes, network
//  path and interfaces, persistent mirroring events, local store files, and every sync-backed model
//  record. Credentials and image bytes are the only deliberate omissions.
//

import CFNetwork
import CloudKit
import CryptoKit
import Darwin
import Foundation
import Network
import os
import SwiftData
import UIKit
import UserNotifications

enum ICloudDiagnosticRecordSampling {
    /// Keep a deterministic, bounded set of full records while the caller separately retains all
    /// record IDs, counts, and hashes. This prevents a large CloudKit history from becoming a
    /// multi-megabyte object graph just to diagnose sync state.
    static func insert(
        _ row: [String: Any], into rows: inout [[String: Any]], limit: Int
    ) {
        guard limit > 0, let name = row["recordName"] as? String else { return }
        if rows.count < limit {
            rows.append(row)
            rows.sort { ($0["recordName"] as? String ?? "") < ($1["recordName"] as? String ?? "") }
            return
        }
        guard let lastName = rows.last?["recordName"] as? String, name < lastName else { return }
        rows[rows.count - 1] = row
        rows.sort { ($0["recordName"] as? String ?? "") < ($1["recordName"] as? String ?? "") }
    }
}

@MainActor
enum ICloudSyncDiagnostics {
    static let schemaVersion = 5
    static let containerIdentifier = "iCloud.org.example.Mapsake"
    static let expectedCoreDataRecordTypes = [
        "CD_Friend", "CD_PassportBook", "CD_PassportStamp", "CD_PhotoImportBatch",
        "CD_PlaceMark", "CD_Profile", "CD_SyncedConfigurationRecord", "CD_MaplightChunk", "CD_MovementChunk", "CD_MovementChange",
    ]

    static func snapshotJSON(marks: MarkController, context: ModelContext) async -> String {
        Log.sync.info("Building explicit iCloud sync diagnostic report")
        let started = Date()
        var collectionErrors: [[String: Any]] = []

        await DataSyncStatus.shared.refresh()
        let entities = await Log.measure("diagnostics.localEntities") {
            await entitySnapshot(marks: marks, context: context, errors: &collectionErrors)
        }
        let cloudKit = await cloudKitSnapshot(errors: &collectionErrors)
        let network = await networkSnapshot(errors: &collectionErrors)
        let generated = Date()

        let report: [String: Any] = [
            "schemaVersion": schemaVersion,
            "reportKind": "mapsake.icloud-sync-diagnostics",
            "generatedAt": date(generated),
            "collectionDurationMilliseconds": Int(generated.timeIntervalSince(started) * 1_000),
            "explicitUserConsent": true,
            "dataDisclosure": [
                "includes": [
                    "CloudKit record, app, device, store, network, interface, record, and relationship identifiers",
                    "local travel records and their stored metadata, including names, coordinates, dates, and notes",
                    "profile, Friends, public-link, passport, and synced configuration metadata",
                    "persistent CloudKit setup/import/export events, including full error chains",
                    "known synchronizable Keychain recovery state",
                ],
                "omits": [
                    "photos and avatar image bytes (byte counts and SHA-256 values are included)",
                    "authentication tokens, API keys, passwords, signing keys, and raw public-link management keys",
                ],
            ],
            "analysisGuide": [
                "purpose": "Compare reports from two devices or diagnose one device without asking the user for another round of basic information.",
                "statusCaveat": "The Manage Data green status means Mapsake opened a CloudKit-backed local store, CKAccountStatus is available, and no retained mirroring event type currently ends in failure. Before the first completed event, transfer health remains unknown.",
                "comparisonOrder": [
                    "Confirm app.build, app.bundleIdentifier, entitlements, cloudKit.containerIdentifier, cloudKit.accountAvailable, and runtimeSyncStatus.modelStoreMode/accountState.",
                    "Compare entities.<type>.recordIDs and recordsByIDSHA256 across devices. Missing raw IDs identify exactly which local records diverge.",
                    "Compare entities.placeMarks.freshStoreCount with entities.placeMarks.markControllerCount. A mismatch indicates a stale in-memory UI projection rather than a missing local store row.",
                    "Inspect entities.profiles.activeRecordCount, preferredProfileID, markControllerProfileID, and the recovered identity match. Multiple legacy profiles may be synced correctly while a device displays the wrong identity.",
                    "Inspect mirroringEvents newest-first. A successful export on the source should be followed by a successful import on the destination; use event IDs, times, stores, and error chains.",
                    "Inspect cloudKit.recordTypeProbes. Every expected Core Data record type must accept a read query in the active environment, even when it currently contains no records.",
                    "Inspect cloudKit live-probe errors, record zones/subscriptions, iCloud identity, entitlements, network path/VPN interfaces/proxy settings, and connectivity probes.",
                    "Compare cloudKit.serverZoneInventory record IDs with entities record IDs. This separates a source export failure from a destination import or UI-refresh failure.",
                    "Use syncComparableSHA256 to compare shared record content across devices. persistentModelID is device-local and is intentionally excluded from that hash.",
                ],
                "healthyMinimum": [
                    "runtimeSyncStatus.modelStoreMode == cloud",
                    "cloudKit.accountStatus == available",
                    "both devices are signed in to the same iCloud account",
                    "a CloudKit zone exists and live queries have no errors",
                    "recent mirroring export/import events succeed",
                    "placeMarks freshStoreCount == markControllerCount",
                    "record IDs and recordsByIDSHA256 match after sync settles",
                ],
            ],
            "app": appSnapshot(),
            "device": deviceSnapshot(),
            "entitlements": entitlementSnapshot(),
            "runtimeSyncStatus": DataSyncStatus.shared.diagnosticSnapshot(),
            "pushDelivery": await pushDeliverySnapshot(),
            "cloudKit": cloudKit,
            "mirroringEvents": mirroringEventSnapshot(),
            "network": network,
            "storage": await storageSnapshot(),
            "synchronizableKeychain": synchronizableKeychainSnapshot(),
            "entities": entities,
            "collectionErrors": collectionErrors,
        ]

        await Task.yield()
        let encoded = Log.measure("diagnostics.icloudEncode") { () -> Data? in
            guard JSONSerialization.isValidJSONObject(report) else { return nil }
            return try? JSONSerialization.data(withJSONObject: SupportPrivacy.diagnostic(report),
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        }
        guard let data = encoded,
              let text = String(data: data, encoding: .utf8) else {
            Log.sync.error("Could not serialize iCloud sync diagnostic report")
            return "{\"schemaVersion\":5,\"reportKind\":\"mapsake.icloud-sync-diagnostics\",\"fatalError\":\"Could not serialize diagnostic report\"}"
        }
        Log.sync.info("Built iCloud sync diagnostic report: \(data.count, privacy: .public) bytes, \(collectionErrors.count, privacy: .public) collection error(s)")
        return text
    }

    // MARK: - App, device, signing, and storage

    private static func appSnapshot() -> [String: Any] {
        let bundle = Bundle.main
        let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
        return [
            "displayName": value(displayName),
            "bundleIdentifier": bundle.bundleIdentifier ?? NSNull(),
            "shortVersion": bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? NSNull(),
            "build": bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? NSNull(),
            "feedbackVersion": FeedbackService.appVersion,
            "estimatedSystemBootDate": date(Date(timeIntervalSinceNow: -ProcessInfo.processInfo.systemUptime)),
            "arguments": ProcessInfo.processInfo.arguments,
            "cloudKitRelevantEnvironment": ProcessInfo.processInfo.environment
                .filter { key, _ in
                    let upper = key.uppercased()
                    return upper.contains("CLOUDKIT") || upper.contains("ICLOUD") || upper.contains("CORE_DATA")
                        || upper.contains("COREDATA") || upper.contains("SQLITE") || upper == "OS_ACTIVITY_MODE"
                },
        ]
    }

    private static func deviceSnapshot() -> [String: Any] {
        let device = UIDevice.current
        let process = ProcessInfo.processInfo
        let fm = FileManager.default
        let stableKey = "diagnostics.installIdentifier"
        let defaults = UserDefaults.standard
        let installID: String
        if let existing = defaults.string(forKey: stableKey) {
            installID = existing
        } else {
            installID = UUID().uuidString
            defaults.set(installID, forKey: stableKey)
        }

        let app = UIApplication.shared
        let state: String = switch app.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
        let refresh: String = switch app.backgroundRefreshStatus {
        case .available: "available"
        case .denied: "denied"
        case .restricted: "restricted"
        @unknown default: "unknown"
        }
        let thermal: String = switch process.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }

        return [
            "diagnosticsInstallIdentifier": installID,
            "identifierForVendor": device.identifierForVendor?.uuidString ?? NSNull(),
            "deviceName": device.name,
            "model": device.model,
            "localizedModel": device.localizedModel,
            "hardwareModel": hardwareModel(),
            "systemName": device.systemName,
            "systemVersion": device.systemVersion,
            "operatingSystemVersion": process.operatingSystemVersionString,
            "processorCount": process.processorCount,
            "activeProcessorCount": process.activeProcessorCount,
            "physicalMemoryBytes": process.physicalMemory,
            "thermalState": thermal,
            "lowPowerMode": process.isLowPowerModeEnabled,
            "systemUptimeSeconds": process.systemUptime,
            "applicationState": state,
            "backgroundRefreshStatus": refresh,
            "protectedDataAvailable": app.isProtectedDataAvailable,
            "localeIdentifier": Locale.current.identifier,
            "preferredLanguages": Locale.preferredLanguages,
            "timeZoneIdentifier": TimeZone.current.identifier,
            "timeZoneOffsetSeconds": TimeZone.current.secondsFromGMT(),
            "iCloudUbiquityIdentityTokenPresent": fm.ubiquityIdentityToken != nil,
            "iCloudUbiquityIdentityTokenDescription": fm.ubiquityIdentityToken.map { String(reflecting: $0) } ?? NSNull(),
            "appSupportDirectory": fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.path ?? NSNull(),
            "documentsDirectory": fm.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? NSNull(),
            "appGroupContainer": fm.containerURL(forSecurityApplicationGroupIdentifier: "group.org.example.Mapsake")?.path ?? NSNull(),
        ]
    }

    private static func entitlementSnapshot() -> [String: Any] {
        let appGroup = "group.org.example.Mapsake"
        #if DEBUG
        let buildConfiguration = "debug"
        let effectiveEnvironment = "development expected"
        #else
        let buildConfiguration = "release"
        let effectiveEnvironment = "production expected from distribution signing"
        #endif
        return [
            "runtimeSignedEntitlementReadSupported": false,
            "runtimeSignedEntitlementReadNote": "iOS does not expose the process SecTask entitlement APIs. These are the app's declared identifiers; the live CloudKit and app-group probes elsewhere in this report prove whether the installed signature can use them.",
            "declaredCloudKitContainerIdentifiers": [containerIdentifier],
            "declaredICloudServices": ["CloudKit"],
            "declaredApplicationGroups": [appGroup],
            "declaredAssociatedDomains": ["applinks:mapsake.app"],
            "declaredAPSEnvironmentInSource": "development (resolved by signing for distribution)",
            "buildConfiguration": buildConfiguration,
            "effectiveCloudKitEnvironmentExpectation": effectiveEnvironment,
            "bundleIdentifier": Bundle.main.bundleIdentifier ?? NSNull(),
            "cloudKitContainerConstructionSucceeded": CKContainer(identifier: containerIdentifier).containerIdentifier == containerIdentifier,
            "appGroupContainerAccessible": FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil,
            "appGroupContainerURL": FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.path ?? NSNull(),
        ]
    }

    private static func pushDeliverySnapshot() async -> [String: Any] {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return [
            "isRegisteredForRemoteNotifications": UIApplication.shared.isRegisteredForRemoteNotifications,
            "authorizationStatus": authorizationStatus(settings.authorizationStatus),
            "alertSetting": notificationSetting(settings.alertSetting),
            "badgeSetting": notificationSetting(settings.badgeSetting),
            "soundSetting": notificationSetting(settings.soundSetting),
            "lockScreenSetting": notificationSetting(settings.lockScreenSetting),
            "notificationCenterSetting": notificationSetting(settings.notificationCenterSetting),
            "carPlaySetting": notificationSetting(settings.carPlaySetting),
            "providesAppNotificationSettings": settings.providesAppNotificationSettings,
            "note": "CloudKit silent pushes do not require visible-notification authorization, but remote-notification registration and background refresh still help diagnose delayed imports.",
        ]
    }

    private static func storageSnapshot() async -> [String: Any] {
        let fm = FileManager.default
        var roots: [StorageDiagnostics.Root] = []
        if let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            roots.append(.init(id: "app-support", url: support))
        }
        if let shared = fm.containerURL(forSecurityApplicationGroupIdentifier: "group.org.example.Mapsake") {
            roots.append(.init(id: "shared", url: shared))
        }
        return await storageSnapshot(roots: roots)
    }

    static func storageSnapshot(roots: [StorageDiagnostics.Root]) async -> [String: Any] {
        // Shared-container stores and hidden external blobs were absent from the old report.
        // Reuse the bounded, metadata-only inventory off-main, including explicit partial errors.
        // No database opening, checkpointing, file contents, absolute paths or cleanup here.
        let inventory = await Task.detached(priority: .utility) {
            StorageDiagnostics.capture(roots: roots, maximumEntries: 25_000, maximumSeconds: 3)
        }.value
        let encoded = (try? inventory.encoded()).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        return [
            "localInventory": encoded ?? NSNull(),
            "cloudQuotaMeasured": false,
            "note": "Local app-support and shared-container bytes only. Not the user's server-side iCloud quota. CloudKit mirroring history, server assets and device backups cannot be inferred from local file sizes. Nothing is deleted or changed.",
        ]
    }

    // MARK: - CloudKit and Core Data event history

    private static func cloudKitSnapshot(errors: inout [[String: Any]]) async -> [String: Any] {
        let container = CKContainer(identifier: containerIdentifier)
        let database = container.privateCloudDatabase
        var result: [String: Any] = [
            "containerIdentifier": container.containerIdentifier ?? containerIdentifier,
            "databaseScope": "private",
            "CKCurrentUserDefaultName": CKCurrentUserDefaultName,
            "expectedCoreDataRecordTypes": expectedCoreDataRecordTypes,
        ]
        var zonesForInventory: [CKRecordZone] = []

        do {
            let status = try await container.accountStatus()
            result["accountStatus"] = accountStatus(status)
        } catch {
            let detail = errorObject(error)
            result["accountStatus"] = "error"
            result["accountStatusError"] = detail
            errors.append(["stage": "cloudKit.accountStatus", "error": detail])
        }

        do {
            _ = try await container.userRecordID()
            result["accountAvailable"] = true
        } catch {
            let detail = errorObject(error)
            result["userRecordIDError"] = detail
            errors.append(["stage": "cloudKit.userRecordID", "error": detail])
        }

        do {
            let zones = try await database.allRecordZones()
            zonesForInventory = zones
            result["recordZones"] = zones.map { zone in
                [
                    "zoneName": zone.zoneID.zoneName,
                    "ownerName": zone.zoneID.ownerName,
                    "capabilitiesRawValue": Int(zone.capabilities.rawValue),
                    "description": String(reflecting: zone),
                ] as [String: Any]
            }.sorted { ($0["zoneName"] as? String ?? "") < ($1["zoneName"] as? String ?? "") }
        } catch {
            let detail = errorObject(error)
            result["recordZonesError"] = detail
            errors.append(["stage": "cloudKit.allRecordZones", "error": detail])
        }

        do {
            let subscriptions = try await database.allSubscriptions()
            result["subscriptions"] = subscriptions.map { subscription in
                [
                    "subscriptionID": subscription.subscriptionID,
                    "type": String(reflecting: type(of: subscription)),
                    "description": String(reflecting: subscription),
                    "notificationInfo": subscription.notificationInfo.map { String(reflecting: $0) } ?? NSNull(),
                ] as [String: Any]
            }.sorted { ($0["subscriptionID"] as? String ?? "") < ($1["subscriptionID"] as? String ?? "") }
        } catch {
            let detail = errorObject(error)
            result["subscriptionsError"] = detail
            errors.append(["stage": "cloudKit.allSubscriptions", "error": detail])
        }

        if !zonesForInventory.isEmpty {
            result["serverZoneInventory"] = await serverZoneInventory(
                database: database, zones: zonesForInventory, errors: &errors)
            result["recordTypeVerification"] = [
                "method": "readOnlyZoneInventory",
                "note": "Record-name query probes are intentionally disabled because SwiftData does not mark recordName queryable."
            ]
        }
        return result
    }

    /// Read-only CloudKit server inventory. Starting from a nil change token returns the zone's
    /// available history/current records without consuming or modifying SwiftData's own mirroring tokens.
    /// A defensive cap prevents a pathological lifetime tombstone history from producing a 200 MB report.
    /// Deleted record IDs remain comparable through a deterministic hash, while a bounded sample avoids
    /// repeating zone metadata thousands of times in the uploaded JSON.
    private static func serverZoneInventory(database: CKDatabase, zones: [CKRecordZone],
                                            errors: inout [[String: Any]]) async -> [String: Any] {
        let maximumRows = 20_000
        let maximumRecordSamples = 250
        let maximumDeletionSamples = 250
        var zoneRows: [[String: Any]] = []
        for zone in zones.sorted(by: { $0.zoneID.zoneName < $1.zoneID.zoneName }) {
            // The default zone does not support record-zone change tokens. SwiftData uses a custom zone.
            if zone.zoneID == CKRecordZone.default().zoneID { continue }
            var token: CKServerChangeToken?
            var records: [[String: Any]] = []
            var recordIDs: [String] = []
            var recordCountsByType: [String: Int] = [:]
            var recordCount = 0
            var deletions: [(recordName: String, recordType: String)] = []
            var pageCount = 0
            var moreComing = false
            var truncated = false
            var zoneError: Any = NSNull()

            repeat {
                do {
                    let page = try await database.recordZoneChanges(
                        inZoneWith: zone.zoneID, since: token, desiredKeys: nil, resultsLimit: 1_000)
                    pageCount += 1
                    for (recordID, outcome) in page.modificationResultsByID {
                        switch outcome {
                        case .success(let modification):
                            let record = modification.record
                            recordCount += 1
                            recordIDs.append(recordID.recordName)
                            recordCountsByType[record.recordType, default: 0] += 1
                            if records.count < maximumRecordSamples
                                || recordID.recordName < (records.last?["recordName"] as? String ?? "") {
                                ICloudDiagnosticRecordSampling.insert(
                                    cloudRecordObject(record), into: &records,
                                    limit: maximumRecordSamples)
                            }
                        case .failure(let error):
                            let detail = errorObject(error)
                            recordCount += 1
                            recordIDs.append(recordID.recordName)
                            recordCountsByType["fetchError", default: 0] += 1
                            ICloudDiagnosticRecordSampling.insert([
                                "recordName": recordID.recordName,
                                "zoneName": recordID.zoneID.zoneName,
                                "ownerName": recordID.zoneID.ownerName,
                                "fetchError": detail,
                            ], into: &records, limit: maximumRecordSamples)
                            errors.append([
                                "stage": "cloudKit.serverZoneInventory.record",
                                "recordName": recordID.recordName,
                                "error": detail,
                            ])
                        }
                    }
                    deletions.append(contentsOf: page.deletions.map {
                        (recordName: $0.recordID.recordName, recordType: $0.recordType)
                    })
                    token = page.changeToken
                    moreComing = page.moreComing
                    if recordCount + deletions.count >= maximumRows {
                        truncated = moreComing
                        moreComing = false
                    }
                } catch {
                    let detail = errorObject(error)
                    zoneError = detail
                    errors.append([
                        "stage": "cloudKit.serverZoneInventory.zone",
                        "zoneName": zone.zoneID.zoneName,
                        "error": detail,
                    ])
                    moreComing = false
                }
            } while moreComing

            deletions.sort { lhs, rhs in
                lhs.recordName == rhs.recordName
                    ? lhs.recordType < rhs.recordType
                    : lhs.recordName < rhs.recordName
            }
            let ids = recordIDs.sorted()
            let deletionRows = deletions.prefix(maximumDeletionSamples).map {
                ["recordName": $0.recordName, "recordType": $0.recordType]
            }
            let deletionCounts = Dictionary(grouping: deletions, by: \.recordType).mapValues(\.count)
            let deletionHashInput = deletions.map { "\($0.recordType):\($0.recordName)" }
            zoneRows.append([
                "zoneName": zone.zoneID.zoneName,
                "ownerName": zone.zoneID.ownerName,
                "pagesFetched": pageCount,
                "recordCount": recordCount,
                "deletionCount": deletions.count,
                "deletionCountsByType": deletionCounts,
                "deletionIDsSHA256": sha256(deletionHashInput.joined(separator: "\n")),
                "deletionSampleLimit": maximumDeletionSamples,
                "deletionsIncluded": deletionRows.count,
                "deletionsOmitted": max(0, deletions.count - deletionRows.count),
                "truncatedAtRows": truncated ? maximumRows : NSNull(),
                "recordIDsSHA256": sha256(ids.joined(separator: "\n")),
                "recordCountsByType": recordCountsByType,
                "recordIDs": ids,
                "recordSampleLimit": maximumRecordSamples,
                "recordsIncluded": records.count,
                "recordsOmitted": max(0, recordCount - records.count),
                "records": records,
                "deletionSamples": deletionRows,
                "error": zoneError,
            ])
            Log.sync.info("CloudKit diagnostic inventory: zone=\(zone.zoneID.zoneName, privacy: .public), records=\(recordCount, privacy: .public), full samples=\(records.count, privacy: .public), deletions=\(deletions.count, privacy: .public), pages=\(pageCount, privacy: .public)")
        }
        return [
            "readOnly": true,
            "maximumRowsPerZone": maximumRows,
            "maximumRecordSamplesPerZone": maximumRecordSamples,
            "maximumDeletionSamplesPerZone": maximumDeletionSamples,
            "zones": zoneRows,
        ]
    }

    private static func cloudRecordObject(_ record: CKRecord) -> [String: Any] {
        var fields: [String: Any] = [:]
        for key in record.allKeys().sorted() {
            guard let field = record[key] else {
                fields[key] = NSNull()
                continue
            }
            let lower = key.lowercased()
            let isCredential = lower.contains("sharecode") || lower.contains("shareid")
                || lower.contains("shareurl") || lower.contains("managekey") || lower.contains("apikey")
                || lower.contains("accesstoken") || lower.contains("refreshtoken")
                || lower.contains("authtoken") || lower.contains("credential")
            if isCredential {
                let reflected = String(reflecting: field)
                fields[key] = [
                    "present": true,
                    "sha256": sha256(reflected),
                    "credentialOmitted": true,
                ] as [String: Any]
            } else {
                fields[key] = jsonSafe(field)
            }
        }
        let raw: [String: Any] = [
            "recordName": record.recordID.recordName,
            "zoneName": record.recordID.zoneID.zoneName,
            "ownerName": record.recordID.zoneID.ownerName,
            "recordType": record.recordType,
            "recordChangeTag": record.recordChangeTag ?? NSNull(),
            "createdAt": record.creationDate.map(date) ?? NSNull(),
            "modifiedAt": record.modificationDate.map(date) ?? NSNull(),
            "creatorRecordName": record.creatorUserRecordID?.recordName ?? NSNull(),
            "modifierRecordName": record.lastModifiedUserRecordID?.recordName ?? NSNull(),
            "parentRecordName": record.parent?.recordID.recordName ?? NSNull(),
            "shareRecordName": record.share?.recordID.recordName ?? NSNull(),
            "fields": fields,
        ]
        return recordWithHash(raw)
    }

    private static func mirroringEventSnapshot() -> [String: Any] {
        let events = CloudSyncEventRecorder.shared.events()
        var counts: [String: Int] = [:]
        var failed: [String: Int] = [:]
        var incomplete: [String: Int] = [:]
        var latest: [String: String] = [:]
        let rows: [[String: Any]] = events.sorted { $0.startDate > $1.startDate }.map { item in
            counts[item.type, default: 0] += 1
            if item.endDate == nil {
                incomplete[item.type, default: 0] += 1
            } else if !item.succeeded {
                failed[item.type, default: 0] += 1
            }
            if latest[item.type] == nil { latest[item.type] = date(item.startDate) }
            return [
                "capturedAt": date(item.capturedAt),
                "identifier": item.identifier,
                "storeIdentifier": item.storeIdentifier,
                "type": item.type,
                "startDate": date(item.startDate),
                "endDate": item.endDate.map(date) ?? NSNull(),
                "durationMilliseconds": item.endDate.map { Int($0.timeIntervalSince(item.startDate) * 1_000) } ?? NSNull(),
                "succeeded": item.succeeded,
                "error": item.error.map(errorObject) ?? NSNull(),
            ]
        }
        return [
            "observerStartedThisBuild": true,
            "persistenceLimit": 500,
            "total": rows.count,
            "countsByType": counts,
            "failedByType": failed,
            "incompleteByType": incomplete,
            "latestStartByType": latest,
            "eventsNewestFirst": rows,
        ]
    }

    // MARK: - Network

    private static func networkSnapshot(errors: inout [[String: Any]]) async -> [String: Any] {
        let monitor = NWPathMonitor()
        monitor.start(queue: DispatchQueue(label: "app.mapsake.diagnostics.network-path"))
        try? await Task.sleep(for: .milliseconds(400))
        let path = monitor.currentPath
        monitor.cancel()

        var pathJSON: [String: Any] = [
            "status": pathStatus(path.status),
            "unsatisfiedReason": unsatisfiedReason(path.unsatisfiedReason),
            "isExpensive": path.isExpensive,
            "isConstrained": path.isConstrained,
            "supportsDNS": path.supportsDNS,
            "supportsIPv4": path.supportsIPv4,
            "supportsIPv6": path.supportsIPv6,
            "debugDescription": path.debugDescription,
            "availableInterfaces": path.availableInterfaces.map {
                ["name": $0.name, "type": interfaceType($0.type)]
            },
            "usedInterfaceTypes": [NWInterface.InterfaceType.wifi, .cellular, .wiredEthernet, .loopback, .other]
                .filter { path.usesInterfaceType($0) }.map(interfaceType),
            "gateways": path.gateways.map { String(reflecting: $0) },
        ]
        if #available(iOS 26.0, macCatalyst 26.0, *) {
            pathJSON["isUltraConstrained"] = path.isUltraConstrained
            pathJSON["linkQuality"] = String(describing: path.linkQuality)
            pathJSON["localEndpoint"] = path.localEndpoint.map { String(reflecting: $0) } ?? NSNull()
            pathJSON["remoteEndpoint"] = path.remoteEndpoint.map { String(reflecting: $0) } ?? NSNull()
        }

        var probes: [[String: Any]] = []
        for rawURL in ["https://api.apple-cloudkit.com", "https://mapsake.app/api/feedback"] {
            guard let url = URL(string: rawURL) else { continue }
            let item = await connectivityProbe(url)
            probes.append(item)
            if item["error"] != nil {
                errors.append(["stage": "network.probe", "url": rawURL, "error": item["error"]!])
            }
        }

        let interfaces = systemInterfaces()
        return [
            "path": pathJSON,
            "systemInterfaces": interfaces,
            "vpnLikeInterfaces": interfaces.filter {
                let name = ($0["name"] as? String ?? "").lowercased()
                return name.hasPrefix("utun") || name.hasPrefix("tun") || name.hasPrefix("tap")
                    || name.hasPrefix("ppp") || name.hasPrefix("ipsec")
            },
            "systemProxySettings": proxySettings(),
            "connectivityProbes": probes,
        ]
    }

    private static func connectivityProbe(_ url: URL) async -> [String: Any] {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: HTTPSRedirectPolicy.download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let start = Date()
        do {
            let (_, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            return [
                "requestedURL": url.absoluteString,
                "finalURL": response.url?.absoluteString ?? NSNull(),
                "durationMilliseconds": Int(Date().timeIntervalSince(start) * 1_000),
                "httpStatus": http?.statusCode ?? NSNull(),
                "mimeType": response.mimeType ?? NSNull(),
                "succeededAtTransportLayer": true,
            ]
        } catch {
            return [
                "requestedURL": url.absoluteString,
                "durationMilliseconds": Int(Date().timeIntervalSince(start) * 1_000),
                "succeededAtTransportLayer": false,
                "error": errorObject(error),
            ]
        }
    }

    private static func systemInterfaces() -> [[String: Any]] {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }

        var rows: [[String: Any]] = []
        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let item = current {
            let value = item.pointee
            let name = String(cString: value.ifa_name)
            if let address = value.ifa_addr {
                let family = Int32(address.pointee.sa_family)
                if family == AF_INET || family == AF_INET6 {
                    let netmask: Any = value.ifa_netmask == nil
                        ? NSNull() : numericAddress(value.ifa_netmask)
                    let destination: Any = value.ifa_dstaddr == nil
                        ? NSNull() : numericAddress(value.ifa_dstaddr)
                    rows.append([
                        "name": name,
                        "family": family == AF_INET ? "IPv4" : "IPv6",
                        "address": numericAddress(address),
                        "netmask": netmask,
                        "destination": destination,
                        "flags": value.ifa_flags,
                        "isUp": (value.ifa_flags & UInt32(IFF_UP)) != 0,
                        "isRunning": (value.ifa_flags & UInt32(IFF_RUNNING)) != 0,
                        "isLoopback": (value.ifa_flags & UInt32(IFF_LOOPBACK)) != 0,
                    ])
                }
            }
            current = value.ifa_next
        }
        return rows.sorted {
            let a = "\($0["name"] ?? "")|\($0["family"] ?? "")|\($0["address"] ?? "")"
            let b = "\($1["name"] ?? "")|\($1["family"] ?? "")|\($1["address"] ?? "")"
            return a < b
        }
    }

    private static func numericAddress(_ address: UnsafePointer<sockaddr>) -> String {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let result = getnameinfo(address, socklen_t(address.pointee.sa_len), &host,
                                 socklen_t(host.count), nil, 0, NI_NUMERICHOST)
        return result == 0 ? String(cString: host) : "getnameinfo-error-\(result)"
    }

    private static func proxySettings() -> Any {
        guard let unmanaged = CFNetworkCopySystemProxySettings() else { return NSNull() }
        return proxyJSONSafe(unmanaged.takeRetainedValue())
    }

    private static func proxyJSONSafe(_ value: Any, depth: Int = 0) -> Any {
        guard depth < 8 else { return String(reflecting: value) }
        if let dictionary = value as? NSDictionary {
            var result: [String: Any] = [:]
            dictionary.forEach { rawKey, rawValue in
                let key = String(describing: rawKey)
                let lower = key.lowercased()
                if lower.contains("password") || lower.contains("secret") || lower.contains("token")
                    || lower.contains("credential") || lower.contains("authentication") {
                    result[key] = "<credential omitted>"
                } else {
                    result[key] = proxyJSONSafe(rawValue, depth: depth + 1)
                }
            }
            return result
        }
        if let array = value as? [Any] { return array.map { proxyJSONSafe($0, depth: depth + 1) } }
        return jsonSafe(value, depth: depth)
    }

    // MARK: - Synchronizable entities and Keychain recovery state

    static func entitySnapshot(marks: MarkController, context: ModelContext,
                               errors: inout [[String: Any]]) async -> [String: Any] {
        // A new context reads independently from the store. Comparing it with MarkController's
        // long-lived array distinguishes a mirroring/import problem from a UI that simply has not reloaded.
        let freshContext = ModelContext(context.container)
        freshContext.autosaveEnabled = false
        let placeRows = await rows(fetched(PlaceMark.self, context: freshContext,
            stage: "PlaceMark", errors: &errors), transform: placeMarkRecord).sorted(by: idOrder)
        let fetchedProfiles = fetched(Profile.self, context: freshContext, stage: "Profile", errors: &errors)
        let profileRows = await rows(fetchedProfiles, transform: profileRecord).sorted(by: idOrder)
        let friendRows = await rows(fetched(Friend.self, context: freshContext,
            stage: "Friend", errors: &errors), transform: friendRecord).sorted(by: idOrder)
        let stampRows = await rows(fetched(PassportStamp.self, context: freshContext,
            stage: "PassportStamp", errors: &errors), transform: stampRecord).sorted(by: idOrder)
        let bookRows = await rows(fetched(PassportBook.self, context: freshContext,
            stage: "PassportBook", errors: &errors), transform: bookRecord).sorted(by: idOrder)
        let batchRows = await rows(fetched(PhotoImportBatch.self, context: freshContext,
            stage: "PhotoImportBatch", errors: &errors), transform: batchRecord).sorted(by: idOrder)
        let configurationRows = await rows(fetched(SyncedConfigurationRecord.self, context: freshContext,
            stage: "SyncedConfigurationRecord", errors: &errors), transform: configurationRecord).sorted(by: idOrder)
        let maplightRows = await rows(fetched(MaplightChunk.self, context: freshContext,
            stage: "MaplightChunk", errors: &errors), transform: maplightRecord).sorted(by: idOrder)

        var markSection = entitySection(placeRows)
        markSection["markControllerCount"] = marks.marks.count
        markSection["freshStoreCount"] = placeRows.count
        markSection["markControllerMatchesFreshStore"] = marks.marks.count == placeRows.count
        markSection["feedbackViewContextHasUnsavedChanges"] = context.hasChanges
        markSection["markControllerRecordIDs"] = marks.marks.map { $0.id.uuidString }.sorted()
        markSection["markControllerRecordIDsSHA256"] = sha256(marks.marks.map { $0.id.uuidString }.sorted().joined(separator: "\n"))
        markSection["byStatus"] = count(placeRows, key: "statusRaw")
        markSection["byKind"] = count(placeRows, key: "kindRaw")
        markSection["bySource"] = count(placeRows, key: "sourceRaw")
        markSection["byStatusAndKind"] = nestedCount(placeRows, first: "statusRaw", second: "kindRaw")
        let visitedRows = placeRows.filter { ($0["statusRaw"] as? String) == "visited" }
        var visitedKinds: [String: Int] = [:]
        var visitedContinents = Set<String>()
        for row in visitedRows {
            if let kind = row["kindRaw"] as? String { visitedKinds[kind, default: 0] += 1 }
            if let continent = row["continentCode"] as? String { visitedContinents.insert(continent) }
        }
        markSection["visitedScreenCounts"] = [
            "countries": visitedKinds["country", default: 0],
            "regions": visitedKinds["region", default: 0],
            "cities": visitedKinds["city", default: 0],
            "airports": visitedKinds["airport", default: 0],
            "continents": visitedContinents.count,
        ]
        let logical = Dictionary(grouping: placeRows) {
            let gid = $0["gazetteerID"] as? String
            let fallback = "\($0["name"] ?? "")|\($0["countryISO2"] ?? "")|\($0["regionCode"] ?? "")"
            return "\($0["kindRaw"] ?? "")|\($0["statusRaw"] ?? "")|\(gid ?? fallback)"
        }.filter { $0.value.count > 1 }
        markSection["logicalDuplicates"] = logical.map { ["key": $0.key, "recordIDs": $0.value.compactMap { $0["id"] as? String }.sorted()] }

        let recoveredShareCode = FriendSharing.recoveredShareCode
        let preferredProfile = Profile.preferred(in: fetchedProfiles, recoveredShareCode: recoveredShareCode)
        var profileSection = entitySection(profileRows)
        profileSection["activeRecordCount"] = fetchedProfiles.filter(\.isActive).count
        profileSection["markControllerProfileID"] = marks.profile?.id.uuidString ?? NSNull()
        profileSection["preferredProfileID"] = preferredProfile?.id.uuidString ?? NSNull()
        profileSection["markControllerUsesPreferredProfile"] = marks.profile?.id == preferredProfile?.id
        profileSection["recoveredShareCode"] = recoveredShareCode ?? NSNull()
        profileSection["preferredMatchesRecoveredShareCode"] = recoveredShareCode != nil
            && preferredProfile?.shareCode == recoveredShareCode

        return [
            "placeMarks": markSection,
            "profiles": profileSection,
            "friends": entitySection(friendRows),
            "passportStamps": entitySection(stampRows),
            "passportBooks": entitySection(bookRows),
            "photoImportBatches": entitySection(batchRows),
            "syncedConfiguration": entitySection(configurationRows),
            "maplightChunks": entitySection(maplightRows),
        ]
    }

    /// All SwiftData objects stay on their owning actor and in the independent read-only context.
    /// Yield every 32 records so large diagnostic reports do not monopolize a frame for seconds.
    /// This is not a repair: every row and its existing wire representation is retained.
    static func rows<T>(_ source: [T], transform: (T) -> [String: Any]) async -> [[String: Any]] {
        var result: [[String: Any]] = []
        result.reserveCapacity(source.count)
        for (index, value) in source.enumerated() {
            if index % 32 == 0 { await Task.yield() }
            result.append(transform(value))
        }
        return result
    }

    private static func fetched<T: PersistentModel>(_ type: T.Type, context: ModelContext, stage: String,
                                                     errors: inout [[String: Any]]) -> [T] {
        do {
            return try context.fetch(FetchDescriptor<T>())
        } catch {
            errors.append(["stage": "swiftData.fetch.\(stage)", "error": errorObject(error)])
            return []
        }
    }

    private static func placeMarkRecord(_ mark: PlaceMark) -> [String: Any] {
        recordWithHash([
            "id": mark.id.uuidString,
            "persistentModelID": String(reflecting: mark.persistentModelID),
            "statusRaw": mark.statusRaw,
            "kindRaw": mark.kindRaw,
            "sourceRaw": mark.sourceRaw,
            "gazetteerID": value(mark.gazetteerID),
            "name": mark.name,
            "subtitle": value(mark.subtitle),
            "latitude": value(mark.latitude),
            "longitude": value(mark.longitude),
            "countryISO2": value(mark.countryISO2),
            "regionCode": value(mark.regionCode),
            "continentCode": value(mark.continentCode),
            "startDate": value(mark.startDate),
            "endDate": value(mark.endDate),
            "note": value(mark.note),
            "presenceDays": mark.presenceDays.sorted().map(date),
            "dayCountOverride": value(mark.dayCountOverride),
            "usesVisitDates": value(mark.usesVisitDates),
            "photoCount": mark.photoCount,
            "createdAt": date(mark.createdAt),
            "updatedAt": date(mark.updatedAt),
            "profileID": mark.profile?.id.uuidString ?? NSNull(),
        ])
    }

    private static func maplightRecord(_ chunk: MaplightChunk) -> [String: Any] {
        recordWithHash([
            "id": chunk.id.uuidString,
            "persistentModelID": String(reflecting: chunk.persistentModelID),
            "profileID": chunk.profileID.uuidString,
            "generationID": chunk.generationID.uuidString,
            "tileKey": chunk.tileKey,
            "originCount": chunk.origins.count,
            "payloadBytes": chunk.encodedOrigins?.count ?? 0,
            "payloadSHA256": chunk.encodedOrigins.map(sha256) ?? NSNull(),
            "createdAt": date(chunk.createdAt),
            "updatedAt": date(chunk.updatedAt),
        ])
    }

    private static func profileRecord(_ profile: Profile) -> [String: Any] {
        recordWithHash([
            "id": profile.id.uuidString,
            "persistentModelID": String(reflecting: profile.persistentModelID),
            "displayName": profile.displayName,
            "createdAt": date(profile.createdAt),
            "isActive": profile.isActive,
            "avatarDataBytes": profile.avatarData?.count ?? 0,
            "avatarDataSHA256": profile.avatarData.map(sha256) ?? NSNull(),
            "shareCode": value(profile.shareCode),
            "homeName": value(profile.homeName),
            "homeSubtitle": value(profile.homeSubtitle),
            "homeCountryISO2": value(profile.homeCountryISO2),
            "homeRegionCode": value(profile.homeRegionCode),
            "homeLatitude": value(profile.homeLatitude),
            "homeLongitude": value(profile.homeLongitude),
            "shareHomeWithFriends": profile.shareHomeWithFriends,
            "publicShareId": value(profile.publicShareId),
            "publicManageKeyPresent": !(profile.publicManageKey?.isEmpty ?? true),
            "publicManageKeySHA256": profile.publicManageKey.map(sha256) ?? NSNull(),
            "isPublicShareOn": profile.isPublicShareOn,
            "publicShareLenses": value(profile.publicShareLenses),
            "publicShareSurfaces": value(profile.publicShareSurfaces),
            "publicShareExpiresAt": value(profile.publicShareExpiresAt),
            "publicShareHasPassword": profile.publicShareHasPassword,
            "publicShareUpdatedAt": value(profile.publicShareUpdatedAt),
            "relationshipMarkIDs": (profile.marks ?? []).map { $0.id.uuidString }.sorted(),
        ])
    }

    private static func friendRecord(_ friend: Friend) -> [String: Any] {
        recordWithHash([
            "id": friend.id.uuidString,
            "persistentModelID": String(reflecting: friend.persistentModelID),
            "displayName": friend.displayName,
            "addedAt": date(friend.addedAt),
            "colorHue": friend.colorHue,
            "isOutgoing": friend.isOutgoing,
            "shareVisited": friend.shareVisited,
            "shareLived": friend.shareLived,
            "shareNext": friend.shareNext,
            "cloudShareURL": value(friend.cloudShareURL),
            "shareZoneName": value(friend.shareZoneName),
            "shareRecordName": value(friend.shareRecordName),
            "isIncoming": friend.isIncoming,
            "cachedStats": cachedSnapshotDiagnostic(friend.cachedStatsJSON),
            "shareCode": value(friend.shareCode),
            "notifyVisited": friend.notifyVisited,
            "notifyLived": friend.notifyLived,
            "notifyNext": friend.notifyNext,
            "notifyCooldownHours": friend.notifyCooldownHours,
            "lastNotifiedAt": value(friend.lastNotifiedAt),
        ])
    }

    private static func stampRecord(_ stamp: PassportStamp) -> [String: Any] {
        recordWithHash([
            "id": stamp.id.uuidString,
            "persistentModelID": String(reflecting: stamp.persistentModelID),
            "countryISO2": stamp.countryISO2,
            "gazetteerID": value(stamp.gazetteerID),
            "placeMarkID": stamp.placeMarkID?.uuidString ?? NSNull(),
            "sourceRaw": stamp.sourceRaw,
            "assetLocalID": value(stamp.assetLocalID),
            "assetCloudID": value(stamp.assetCloudID),
            "pointOfEntryName": value(stamp.pointOfEntryName),
            "pointOfEntryGazetteerID": value(stamp.pointOfEntryGazetteerID),
            "methodRaw": value(stamp.methodRaw),
            "directionRaw": value(stamp.directionRaw),
            "entryDate": value(stamp.entryDate),
            "note": value(stamp.note),
            "pageNumber": value(stamp.pageNumber),
            "isFavorite": stamp.isFavorite,
            "bookID": stamp.bookID?.uuidString ?? NSNull(),
            "ocrText": value(stamp.ocrText),
            "cropRect": value(stamp.cropRect),
            "createdAt": date(stamp.createdAt),
            "updatedAt": date(stamp.updatedAt),
        ])
    }

    private static func bookRecord(_ book: PassportBook) -> [String: Any] {
        recordWithHash([
            "id": book.id.uuidString,
            "persistentModelID": String(reflecting: book.persistentModelID),
            "name": book.name,
            "issuingCountryISO2": value(book.issuingCountryISO2),
            "validFrom": value(book.validFrom),
            "validTo": value(book.validTo),
            "isCurrent": book.isCurrent,
            "coverStyleRaw": book.coverStyleRaw,
            "docType": value(book.docType),
            "passportNumber": value(book.passportNumber),
            "surname": value(book.surname),
            "givenNames": value(book.givenNames),
            "nationalityISO2": value(book.nationalityISO2),
            "dateOfBirth": value(book.dateOfBirth),
            "placeOfBirth": value(book.placeOfBirth),
            "photoSourceRaw": value(book.photoSourceRaw),
            "photoAssetLocalID": value(book.photoAssetLocalID),
            "photoAssetCloudID": value(book.photoAssetCloudID),
            "createdAt": date(book.createdAt),
            "updatedAt": date(book.updatedAt),
        ])
    }

    private static func batchRecord(_ batch: PhotoImportBatch) -> [String: Any] {
        recordWithHash([
            "id": batch.id.uuidString,
            "persistentModelID": String(reflecting: batch.persistentModelID),
            "importedAt": date(batch.importedAt),
            "photoCount": batch.photoCount,
            "createdMarkIDs": batch.createdMarkIDs.map(\.uuidString).sorted(),
            "note": value(batch.note),
        ])
    }

    private static func configurationRecord(_ record: SyncedConfigurationRecord) -> [String: Any] {
        let decodedPayload: Any
        if let payload = record.payload,
           let object = try? JSONSerialization.jsonObject(with: payload) {
            decodedPayload = object
        } else {
            decodedPayload = NSNull()
        }
        return recordWithHash([
            "id": record.id.uuidString,
            "persistentModelID": String(reflecting: record.persistentModelID),
            "key": record.key,
            "payloadBytes": record.payload?.count ?? 0,
            "payloadSHA256": record.payload.map(sha256) ?? NSNull(),
            "decodedPayload": decodedPayload,
            "updatedAt": date(record.updatedAt),
            "isDeleted": record.isTombstone,
            "isInitialSeed": record.isInitialSeed,
            "isDefaultValue": record.isDefaultValue,
        ])
    }

    private static func synchronizableKeychainSnapshot() -> [String: Any] {
        let friendsCode = Keychain.get("friends.shareCode", synced: true)
        let publicID = Keychain.get(PublicShareService.recoveryShareIDKey, synced: true)
        let publicManageKey = Keychain.get(PublicShareService.recoveryManageKey, synced: true)
        let roster = FriendRoster.load()
        return [
            "friendsShareCode": value(friendsCode),
            "friendsRoster": roster.map { ["code": $0.code, "name": $0.name, "hue": $0.hue] as [String: Any] },
            "publicShareID": value(publicID),
            "publicManageKeyPresent": !(publicManageKey?.isEmpty ?? true),
            "publicManageKeySHA256": publicManageKey.map(sha256) ?? NSNull(),
            "note": "Known synchronizable recovery items only; iOS does not permit enumerating another app's or the user's full iCloud Keychain.",
        ]
    }

    private static func cachedSnapshotDiagnostic(_ raw: String?) -> Any {
        guard let raw else { return NSNull() }
        var decoded: Any = NSNull()
        if let data = raw.data(using: .utf8),
           var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let avatar = object["avatar"] as? String {
                object["avatar"] = [
                    "base64CharacterCount": avatar.count,
                    "decodedBytes": Data(base64Encoded: avatar)?.count ?? 0,
                    "sha256": sha256(avatar),
                    "bytesOmitted": true,
                ] as [String: Any]
            }
            decoded = object
        }
        return [
            "utf8Bytes": raw.utf8.count,
            "sha256": sha256(raw),
            "decodedWithAvatarBytesOmitted": decoded,
        ]
    }

    // MARK: - JSON and formatting helpers

    private static func entitySection(_ records: [[String: Any]]) -> [String: Any] {
        let ids = records.compactMap { $0["id"] as? String }.sorted()
        let duplicateIDs = Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }
        let comparableRecords = records.map(syncComparableObject)
        return [
            "count": records.count,
            "recordIDs": ids,
            "recordIDsSHA256": sha256(ids.joined(separator: "\n")),
            "recordsByIDSHA256": digestObject(records),
            "syncComparableRecordsByIDSHA256": digestObject(comparableRecords),
            "duplicateIDs": duplicateIDs.map { ["id": $0.key, "count": $0.value.count] },
            "records": records,
        ]
    }

    private static func recordWithHash(_ fields: [String: Any]) -> [String: Any] {
        var copy = fields
        copy["recordSHA256"] = digestObject(fields)
        copy["syncComparableSHA256"] = digestObject(syncComparableObject(fields))
        return copy
    }

    /// SwiftData's persistentModelID encodes a device-local store URL/object ID. It is useful when
    /// diagnosing one database, but including it in cross-device hashes made identical records look
    /// different. Stable model IDs, fields, and relationships remain in the comparable hash.
    private static func syncComparableObject(_ record: [String: Any]) -> [String: Any] {
        record.filter { key, _ in
            key != "persistentModelID" && key != "recordSHA256" && key != "syncComparableSHA256"
        }
    }

    private static func count(_ records: [[String: Any]], key: String) -> [String: Int] {
        records.reduce(into: [String: Int]()) { result, row in
            result[row[key] as? String ?? "<null>", default: 0] += 1
        }
    }

    private static func nestedCount(_ records: [[String: Any]], first: String, second: String) -> [String: [String: Int]] {
        records.reduce(into: [String: [String: Int]]()) { result, row in
            let a = row[first] as? String ?? "<null>"
            let b = row[second] as? String ?? "<null>"
            result[a, default: [:]][b, default: 0] += 1
        }
    }

    private static func idOrder(_ lhs: [String: Any], _ rhs: [String: Any]) -> Bool {
        (lhs["id"] as? String ?? "") < (rhs["id"] as? String ?? "")
    }

    // Actor-confined and immutable after construction. Preserve the exact diagnostic/hash wire
    // format without constructing tens of thousands of expensive formatters per report.
    private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func date(_ value: Date) -> String {
        dateFormatter.string(from: value)
    }

    private static func value(_ value: String?) -> Any { value ?? NSNull() }
    private static func value(_ value: Date?) -> Any { value.map(date) ?? NSNull() }
    private static func value(_ value: Double?) -> Any { value ?? NSNull() }
    private static func value(_ value: Bool?) -> Any { value ?? NSNull() }
    private static func value(_ value: Int?) -> Any { value ?? NSNull() }

    private static func sha256(_ text: String) -> String { sha256(Data(text.utf8)) }
    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private static func digestObject(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return sha256(String(reflecting: object)) }
        return sha256(data)
    }

    private static func errorObject(_ error: Error) -> [String: Any] {
        errorObject(CloudSyncEventRecorder.errorRecord(error))
    }
    private static func errorObject(_ error: CloudSyncEventRecorder.ErrorRecord) -> [String: Any] {
        [
            "domain": error.domain,
            "code": error.code,
            "description": error.description,
            "failureReason": error.failureReason ?? NSNull(),
            "recoverySuggestion": error.recoverySuggestion ?? NSNull(),
            "debugDescription": error.debugDescription,
            "userInfo": error.userInfo,
            "partialErrors": error.partialErrors.mapValues { errorObject($0) },
            "underlying": error.underlying.map { errorObject($0) } ?? NSNull(),
        ]
    }

    private static func jsonSafe(_ value: Any, depth: Int = 0) -> Any {
        guard depth < 8 else { return String(reflecting: value) }
        if value is NSNull || value is String || value is NSNumber || value is Bool
            || value is Int || value is Int64 || value is UInt64 || value is Double { return value }
        if let dateValue = value as? Date { return date(dateValue) }
        if let data = value as? Data {
            return ["bytes": data.count, "sha256": sha256(data), "bytesOmitted": true]
        }
        if let array = value as? [Any] { return array.map { jsonSafe($0, depth: depth + 1) } }
        if let dictionary = value as? [AnyHashable: Any] {
            return dictionary.reduce(into: [String: Any]()) {
                $0[String(describing: $1.key)] = jsonSafe($1.value, depth: depth + 1)
            }
        }
        if let dictionary = value as? NSDictionary {
            var result: [String: Any] = [:]
            dictionary.forEach { result[String(describing: $0)] = jsonSafe($1, depth: depth + 1) }
            return result
        }
        return String(reflecting: value)
    }

    private static func accountStatus(_ status: CKAccountStatus) -> String {
        switch status {
        case .available: "available"
        case .noAccount: "noAccount"
        case .restricted: "restricted"
        case .couldNotDetermine: "couldNotDetermine"
        case .temporarilyUnavailable: "temporarilyUnavailable"
        @unknown default: "unknown(\(status.rawValue))"
        }
    }

    private static func pathStatus(_ status: NWPath.Status) -> String {
        switch status {
        case .satisfied: "satisfied"
        case .unsatisfied: "unsatisfied"
        case .requiresConnection: "requiresConnection"
        @unknown default: "unknown"
        }
    }

    private static func unsatisfiedReason(_ reason: NWPath.UnsatisfiedReason) -> String {
        String(describing: reason)
    }

    private static func interfaceType(_ type: NWInterface.InterfaceType) -> String {
        switch type {
        case .wifi: "wifi"
        case .cellular: "cellular"
        case .wiredEthernet: "wiredEthernet"
        case .loopback: "loopback"
        case .other: "other"
        @unknown default: "unknown"
        }
    }

    private static func authorizationStatus(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: "notDetermined"
        case .denied: "denied"
        case .authorized: "authorized"
        case .provisional: "provisional"
        case .ephemeral: "ephemeral"
        @unknown default: "unknown"
        }
    }

    private static func notificationSetting(_ setting: UNNotificationSetting) -> String {
        switch setting {
        case .notSupported: "notSupported"
        case .disabled: "disabled"
        case .enabled: "enabled"
        @unknown default: "unknown"
        }
    }

    private static func hardwareModel() -> String {
        var size: size_t = 0
        guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &bytes, &size, nil, 0) == 0 else { return "unknown" }
        return String(cString: bytes)
    }
}
