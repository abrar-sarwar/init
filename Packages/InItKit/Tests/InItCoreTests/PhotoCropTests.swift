import Foundation
import InItCore
import Testing

@Suite("Profile photo and banner crop geometry")
struct PhotoCropTests {
    @Test("an unzoomed banner crop is the widest centred 5:2 window")
    func bannerIdentity() {
        let crop = ProfileImageFormat.banner.identityCrop
        // A 4:3 photo: the banner takes the full width and a centred band of its height.
        let rect = crop.sourceRect(imageWidth: 4000, imageHeight: 3000)
        #expect(rect.width == 4000)
        #expect(rect.height == 1600)
        #expect(rect.x == 0)
        #expect(rect.y == 700)
        // A very wide panorama: the banner takes the full height and a centred slice of its width.
        let wide = crop.sourceRect(imageWidth: 6000, imageHeight: 1000)
        #expect(wide.height == 1000)
        #expect(wide.width == 2500)
        #expect(wide.x == 1750)
    }

    @Test("zoom shrinks the window around the centre and is limited")
    func zoom() {
        let crop = PhotoCrop(aspect: 2.5, zoom: 2)
        let rect = crop.sourceRect(imageWidth: 4000, imageHeight: 3000)
        #expect(rect.width == 2000)
        #expect(rect.height == 800)
        #expect(rect.x == 1000)
        #expect(rect.y == 1100)
        #expect(PhotoCrop(zoom: 0.1).zoom == 1)
        #expect(PhotoCrop(zoom: 50).zoom == PhotoCrop.maxZoom)
        #expect(PhotoCrop(aspect: -3).aspect == 1, "a nonsensical shape falls back to square")
        #expect(PhotoCrop(zoom: .nan).zoom == 1)
    }

    @Test("repositioning can never reveal anything outside the photo", arguments: [1.0, 2.5])
    func clampedDrag(aspect: Double) {
        for zoom in [1.0, 1.7, 5] {
            for (dx, dy) in [(99.0, 99.0), (-99, 99), (99, -99), (-99, -99), (0.1, -0.2)] {
                let crop = PhotoCrop(aspect: aspect, zoom: zoom).moved(byX: dx, y: dy, imageWidth: 3024, imageHeight: 4032)
                let rect = crop.sourceRect(imageWidth: 3024, imageHeight: 4032)
                #expect(rect.x >= -1e-9 && rect.y >= -1e-9)
                #expect(rect.x + rect.width <= 3024 + 1e-9)
                #expect(rect.y + rect.height <= 4032 + 1e-9)
                #expect(abs(rect.width / rect.height - aspect) < 1e-9, "the window keeps its shape")
            }
        }
    }

    @Test("dragging right shows more of the left of the photo")
    func dragDirection() {
        let centred = PhotoCrop(aspect: 1, zoom: 2).sourceRect(imageWidth: 1000, imageHeight: 1000)
        let right = PhotoCrop(aspect: 1, zoom: 2).moved(byX: 0.25, y: 0, imageWidth: 1000, imageHeight: 1000)
            .sourceRect(imageWidth: 1000, imageHeight: 1000)
        #expect(right.x < centred.x)
        #expect(right.y == centred.y)
    }

    @Test("zooming out again pulls an earlier drag back inside the photo")
    func zoomOutClamps() {
        let dragged = PhotoCrop(aspect: 1, zoom: 4).moved(byX: 1.5, y: 0, imageWidth: 1000, imageHeight: 1000)
        #expect(dragged.offsetX == 1.5)
        let out = dragged.zoomed(to: 1, imageWidth: 1000, imageHeight: 1000)
        #expect(out.offsetX == 0, "at zoom 1 a square photo has no room to move")
    }

    @Test("the square case matches the circle crop exactly")
    func circleCropAgrees() {
        let circle = CircleCrop(zoom: 2.3, offsetX: 0.4, offsetY: -0.7)
        let a = circle.sourceRect(imageWidth: 1600, imageHeight: 1200)
        let b = PhotoCrop(aspect: 1, zoom: 2.3, offsetX: 0.4, offsetY: -0.7).sourceRect(imageWidth: 1600, imageHeight: 1200)
        #expect(a.x == b.x && a.y == b.y && a.side == b.width && b.width == b.height)
        #expect(CircleCrop(circle.photoCrop) == circle)
    }

    @Test("formats exist only for a person's own photo and banner")
    func formats() {
        #expect(ProfileImageFormat.forKind(.avatar) == .avatar)
        #expect(ProfileImageFormat.forKind(.banner) == .banner)
        #expect(ProfileImageFormat.forKind(.circleAvatar) == nil)
        #expect(ProfileImageFormat.forKind(.video) == nil)
        let banner = ProfileImageFormat.banner
        #expect(Double(banner.pixelWidth) / Double(banner.pixelHeight) == banner.aspect)
        #expect(ProfileImageFormat.avatar.pixelWidth == ProfileImageFormat.avatar.pixelHeight)
        #expect(banner.targetBytes < MediaKind.banner.maxBytes)
    }

    @Test("a stored photo URL follows the app's media folder when the container moves")
    func rebasing() {
        let now = URL(fileURLWithPath: "/containers/NEW/Library/InIt/media", isDirectory: true)
        let old = URL(fileURLWithPath: "/containers/OLD/Library/InIt/media/00000000-avatar-abc.jpg")
        #expect(MediaLocation.rebased(old, into: now)?.path == "/containers/NEW/Library/InIt/media/00000000-avatar-abc.jpg")
        let current = now.appendingPathComponent("x.jpg")
        #expect(MediaLocation.rebased(current, into: now) == current)
        let remote = URL(string: "https://example.com/media/a.jpg")
        #expect(MediaLocation.rebased(remote, into: now) == remote, "remote pictures are never touched")
        let elsewhere = URL(fileURLWithPath: "/tmp/init-media/a.jpg")
        #expect(MediaLocation.rebased(elsewhere, into: now) == elsewhere, "only files from a media folder move")
        #expect(MediaLocation.rebased(nil, into: now) == nil)
    }

    @Test("rebasing leaves alone a URL with dot-dot, dot or empty path components")
    func rebasingRejectsTricks() {
        let now = URL(fileURLWithPath: "/containers/NEW/Library/InIt/media", isDirectory: true)
        for path in [
            "/containers/OLD/Library/InIt/media/../../../../etc/media/x.jpg",
            "/containers/OLD/Library/InIt/media/./x.jpg",
            "/containers/OLD/Library/InIt//media/x.jpg",
            "/containers/OLD/media/..",
        ] {
            let url = URL(string: "file://" + path)
            #expect(MediaLocation.rebased(url, into: now) == url, "\(path) is not moved")
        }
    }

    @Test("only an https picture may be shown to others; a device copy shows a local one to its owner")
    func localPictures() {
        let file = URL(fileURLWithPath: "/media/a.jpg")
        let web = URL(string: "https://example.com/a.jpg")
        #expect(LocalProfilePictures.outgoing(file) == nil)
        #expect(LocalProfilePictures.outgoing(URL(string: "http://example.com/a.jpg")) == nil)
        #expect(LocalProfilePictures.outgoing(web) == web)
        #expect(LocalProfilePictures.restored(local: file, published: nil) == file)
        #expect(LocalProfilePictures.restored(local: file, published: web) == web, "a picture set on another device wins")
        #expect(LocalProfilePictures.restored(local: nil, published: web) == web)
        #expect(LocalProfilePictures.restored(local: nil, published: nil) == nil)
    }
}
