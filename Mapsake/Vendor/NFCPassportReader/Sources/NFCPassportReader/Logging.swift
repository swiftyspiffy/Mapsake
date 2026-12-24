//
//  Logging.swift
//  NFCTest
//
//  Created by Andy Qua on 11/06/2019.
//  Copyright © 2019 Andy Qua. All rights reserved.
//

import Foundation
import OSLog


extension Logger {
    // Mapsake privacy patch: upstream debug statements include MRZ-derived access keys,
    // decrypted APDU payloads, and secure-messaging session material. Keep every reader
    // category disabled in all configurations so passport secrets never enter unified logs.
    static let passportReader = Logger(.disabled)
    static let tagReader = Logger(.disabled)
    static let secureMessaging = Logger(.disabled)
    static let openSSL = Logger(.disabled)
    static let bac = Logger(.disabled)
    static let chipAuth = Logger(.disabled)
    static let pace = Logger(.disabled)
}
