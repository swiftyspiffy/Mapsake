import Foundation
import SwiftUI
import UIKit

/// Keep Journal and Wikipedia images on HTTPS even if they redirect to an
/// address covered by the local Immich exception in the app's ATS settings.
struct HTTPSImage<Content: View, Placeholder: View>: View {
    let url: URL
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                content(Image(uiImage: image))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            image = nil
            guard url.isHTTPS,
                  let (data, response) = try? await URLSession.httpsDownloads.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  response.url?.isHTTPS == true, !Task.isCancelled else { return }
            image = UIImage(data: data)
        }
    }
}
