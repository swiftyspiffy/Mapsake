//
//  NearbyFriendService.swift
//  Mapsake
//
//  Two phones with the app open discover each other over the local network and swap one-time invite
//  tokens, so friending is a tap with no link to send. Each side advertises + browses; on connect
//  both send their token, and the received token is accepted through the normal invite flow.
//

import Foundation
import Combine
import MultipeerConnectivity
import UIKit
import OSLog

final class NearbyFriendService: NSObject, ObservableObject {
    enum Phase: Equatable { case idle, searching, connecting, exchanged }
    @Published var phase: Phase = .idle
    @Published var peerName: String?

    private let serviceType = "vln-friend"
    private let peerID = MCPeerID(displayName: UIDevice.current.name)
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var myToken = ""
    private var onReceive: ((String) -> Void)?

    /// Start advertising + browsing. `onReceive` fires (on the main actor) with the peer's invite token.
    func start(myToken: String, myName: String, onReceive: @escaping (String) -> Void) {
        self.myToken = myToken
        self.onReceive = onReceive
        let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        self.session = session
        let adv = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: ["name": myName], serviceType: serviceType)
        adv.delegate = self; adv.startAdvertisingPeer(); advertiser = adv
        let br = MCNearbyServiceBrowser(peer: peerID, serviceType: serviceType)
        br.delegate = self; br.startBrowsingForPeers(); browser = br
        DispatchQueue.main.async { self.phase = .searching }
        Log.sync.info("Nearby: started advertising + browsing")
    }

    func stop() {
        advertiser?.stopAdvertisingPeer(); browser?.stopBrowsingForPeers(); session?.disconnect()
        advertiser = nil; browser = nil; session = nil
    }

    private func sendToken() {
        guard let session, let data = myToken.data(using: .utf8), !session.connectedPeers.isEmpty else { return }
        try? session.send(data, toPeers: session.connectedPeers, with: .reliable)
    }
}

extension NearbyFriendService: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                 withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async { self.peerName = info?["name"] ?? peerID.displayName; self.phase = .connecting }
        if let session { browser.invitePeer(peerID, to: session, withContext: nil, timeout: 20) }
    }
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}

extension NearbyFriendService: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(true, session)
    }
}

extension NearbyFriendService: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        if state == .connected {
            DispatchQueue.main.async { self.phase = .connecting }
            sendToken()
        }
    }
    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let token = String(data: data, encoding: .utf8), !token.isEmpty else { return }
        Log.sync.info("Nearby: received peer invite token")
        DispatchQueue.main.async {
            // The exchange is done: stop advertising + browsing (the radios otherwise stay busy
            // until the sheet closes). The SESSION stays connected so the peer's own token
            // delivery can't be cut off mid-exchange; AddFriendView's onDisappear does the full stop().
            self.advertiser?.stopAdvertisingPeer()
            self.browser?.stopBrowsingForPeers()
            self.advertiser = nil
            self.browser = nil
            self.phase = .exchanged
            self.onReceive?(token)
        }
    }
    func session(_ s: MCSession, didReceive stream: InputStream, withName name: String, fromPeer peerID: MCPeerID) {}
    func session(_ s: MCSession, didStartReceivingResourceWithName name: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ s: MCSession, didFinishReceivingResourceWithName name: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
