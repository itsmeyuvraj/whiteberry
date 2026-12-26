import SwiftUI
import CoreImage.CIFilterBuiltins
import AppKit

/// Generates a scannable BBM PIN barcode QR code using CoreImage (`CIQRCodeGenerator`).
public struct QRCodeView: View {
    public let payload: String
    public var size: CGFloat = 180

    private let context = CIContext()

    public init(payload: String, size: CGFloat = 180) {
        self.payload = payload
        self.size = size
    }

    public var body: some View {
        VStack(spacing: 10) {
            if let image = generateQR(from: payload) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .padding(12)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(BB10Theme.electricBlue, lineWidth: 2)
                    )
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(BB10Theme.raisedCard)
                    .frame(width: size, height: size)
                    .overlay(Text("QR Unavailable").foregroundStyle(BB10Theme.textMuted))
            }
            Text("Scan to add PIN")
                .font(.caption.weight(.semibold))
                .foregroundStyle(BB10Theme.textSecondary)
        }
    }

    private func generateQR(from string: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }

    /// Decodes a BBM PIN QR code from a dropped or selected image file.
    public static func decodePIN(fromImageURL url: URL) -> String? {
        guard let ciImage = CIImage(contentsOf: url) else { return nil }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        guard let features = detector?.features(in: ciImage) as? [CIQRCodeFeature] else { return nil }
        for f in features {
            if let str = f.messageString {
                if str.hasPrefix("bbm://") {
                    return String(str.dropFirst("bbm://".count)).prefix(8).uppercased()
                }
                let norm = HardwareIdentity.normalizePIN(str)
                if HardwareIdentity.isValidPIN(norm) { return norm }
            }
        }
        return nil
    }
}
