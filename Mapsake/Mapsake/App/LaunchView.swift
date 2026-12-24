//
//  LaunchView.swift
//  Mapsake
//
//  A short, slick cold-launch animation: a glowing globe rises, then the Mapsake
//  wordmark pops in with its accent dot, before the whole thing fades to reveal
//  the app.
//

import SwiftUI

struct LaunchView: View {
    var returningUser = false
    let visited: Color
    let lived: Color
    let next: Color
    var onReadyForAtlas: () -> Void
    var onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wordmarkShown = false
    @State private var globeIn = false
    @State private var ring = false
    @State private var fade = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.06, green: 0.09, blue: 0.17), .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 30) {
                ZStack {
                    Circle()
                        .strokeBorder(visited.opacity(0.5), lineWidth: 2)
                        .frame(width: 132, height: 132)
                        // Reduce Motion: a static halo around the logo instead of the pulse.
                        .scaleEffect(reduceMotion ? 1.18 : (ring ? 1.25 : 0.7))
                        .opacity(reduceMotion ? 0.5 : (ring ? 0 : 0.9))
                    Image("app_logo")
                        .resizable()
                        .frame(width: 112, height: 112)
                        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
                        .shadow(color: .blue.opacity(0.6), radius: 26)
                        .scaleEffect(reduceMotion || globeIn ? 1 : 0.55)
                        .opacity(globeIn ? 1 : 0)
                }

                // "Mapsake" wordmark enters with compositor-only properties. Do not restore the
                // old animated blur: its first shader compilation stalled launch by 100-125ms.
                HStack(spacing: 0) {
                    Text(verbatim: "Mapsake").foregroundStyle(.white)
                    Text(verbatim: ".").foregroundStyle(visited)
                }
                .opacity(wordmarkShown ? 1 : 0)
                .offset(y: reduceMotion || wordmarkShown ? 0 : 14)
                .font(.system(size: 34, weight: .bold, design: .rounded))
            }
            .scaleEffect(fade && !reduceMotion ? 1.08 : 1)
            .opacity(fade ? 0 : 1)
        }
        .onAppear { PerformanceMonitor.shared.beginFrameContext("launch") }
        .onDisappear { PerformanceMonitor.shared.endFrameContext("launch") }
        .task {
            // Root bootstrap performs the one required synchronous marks load. Keep the splash
            // static for that brief interval, then start motion only when the main thread is free.
            // A deadline prevents a damaged store from trapping the user on an inert launch view.
            let deadline = ContinuousClock().now.advanced(by: .seconds(1.5))
            while !PerfStore.shared.hasLaunchMilestone("firstInteractive"),
                  ContinuousClock().now < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
            PerfStore.shared.markLaunch("splashAnimationStart")
            await run()
        }
    }

    private func run() async {
        if returningUser {
            // The saved app shell is useful before MapKit has tiles. Keep all historical launch
            // milestones, but do not hold returning users behind a decorative minimum duration.
            PerfStore.shared.markLaunch("splashAnimationSettled")
            onReadyForAtlas()
            PerfStore.shared.markLaunch("splashFadeStarted")
            PerfStore.shared.markLaunch("splashAnimationFinished")
            onFinish()
            return
        }
        let start = ContinuousClock().now
        if reduceMotion {
            // Reduce Motion: the ring holds a static halo pose and the globe arrives as a plain fade.
            withAnimation(.easeIn(duration: 0.3)) { globeIn = true }
        } else {
            withAnimation(.spring(duration: 0.5, bounce: 0.4)) { globeIn = true }
            // One pulse, not a repeating animation. The splash becomes intentionally still before
            // MapKit starts, so the globe's first Metal frame cannot visibly freeze launch motion.
            withAnimation(.easeOut(duration: 0.55)) { ring = true }
        }
        await sleep(until: start.advanced(by: .milliseconds(230)))
        withAnimation(reduceMotion ? .easeIn(duration: 0.25) : .spring(duration: 0.36, bounce: 0.3)) {
            wordmarkShown = true
        }
        // Leave a short, fully static settling gap after the wordmark spring before the live Atlas
        // enters the view tree. Starting MapKit on the very next display frame can still compete
        // with Core Animation committing the spring's final state and produce a visible hitch.
        // Hold this static pose while MapKit renders its expensive first frame behind the splash.
        await sleep(until: start.advanced(by: .milliseconds(650)))
        PerfStore.shared.markLaunch("splashAnimationSettled")
        onReadyForAtlas()

        let atlasDeadline = start.advanced(by: .seconds(3))
        while !PerfStore.shared.hasLaunchMilestone("atlasContentRendered"),
              ContinuousClock().now < atlasDeadline {
            try? await Task.sleep(for: .milliseconds(20))
        }

        // Keep the original minimum presentation time. If Atlas misses the deadline, reveal rather
        // than trapping the user on the splash indefinitely.
        await sleep(until: start.advanced(by: .milliseconds(1_350)))
        PerfStore.shared.markLaunch("splashFadeStarted")
        // Atlas is already fully rendered here. A compact fade keeps the reveal polished without
        // adding a fixed tail after MapKit has finished its work.
        withAnimation(.easeIn(duration: 0.12)) { fade = true }
        try? await Task.sleep(for: .milliseconds(100))
        PerfStore.shared.markLaunch("splashAnimationFinished")
        onFinish()
    }

    private func sleep(until deadline: ContinuousClock.Instant) async {
        let now = ContinuousClock().now
        if now < deadline {
            try? await Task.sleep(for: deadline - now)
        }
    }
}

#Preview {
    LaunchView(visited: .orange, lived: .green, next: .blue,
               onReadyForAtlas: {}, onFinish: {})
        .preferredColorScheme(.dark)
}
