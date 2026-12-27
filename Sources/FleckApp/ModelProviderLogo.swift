#if os(macOS)
  import AppKit
  import SwiftUI

  @MainActor
  enum ModelProviderLogo {
    private static var cache: [ModelLibraryProvider: NSImage] = [:]
    private static var categoryCache: NSImage?

    static func image(for provider: ModelLibraryProvider) -> NSImage? {
      if let cached = cache[provider] { return cached }
      guard let svg = svg(for: provider), let image = NSImage(data: Data(svg.utf8)) else { return nil }
      image.isTemplate = provider == .fleck
      cache[provider] = image
      return image
    }

    static var filingIcon: NSImage? {
      if let categoryCache { return categoryCache }
      let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24"><path d="M3 7.5A1.5 1.5 0 0 1 4.5 6H9l2 2h8.5A1.5 1.5 0 0 1 21 9.5v8a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 17.5zM12 11v5M9.5 13.5 12 16l2.5-2.5" fill="none" stroke="#000000" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"/></svg>
        """
      categoryCache = NSImage(data: Data(svg.utf8))
      categoryCache?.isTemplate = true
      return categoryCache
    }

    private static func svg(for provider: ModelLibraryProvider) -> String? {
      switch provider {
      case .nvidia:
        """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path fill="#76B900" d="M8.948 8.798v-1.43a6.7 6.7 0 0 1 .424-.018c3.922-.124 6.493 3.374 6.493 3.374s-2.774 3.851-5.75 3.851c-.398 0-.787-.062-1.158-.185v-4.346c1.528.185 1.837.857 2.747 2.385l2.04-1.714s-1.492-1.952-4-1.952a6.016 6.016 0 0 0-.796.035m0-4.735v2.138l.424-.027c5.45-.185 9.01 4.47 9.01 4.47s-4.08 4.964-8.33 4.964c-.37 0-.733-.035-1.095-.097v1.325c.3.035.61.062.91.062 3.957 0 6.82-2.023 9.593-4.408.459.371 2.34 1.263 2.73 1.652-2.633 2.208-8.772 3.984-12.253 3.984-.335 0-.653-.018-.971-.053v1.864H24V4.063zm0 10.326v1.131c-3.657-.654-4.673-4.46-4.673-4.46s1.758-1.944 4.673-2.262v1.237H8.94c-1.528-.186-2.73 1.245-2.73 1.245s.68 2.412 2.739 3.11M2.456 10.9s2.164-3.197 6.5-3.533V6.201C4.153 6.59 0 10.653 0 10.653s2.35 6.802 8.948 7.42v-1.237c-4.84-.6-6.492-5.936-6.492-5.936z"/></svg>
        """
      case .google:
        """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">\
        <path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/>\
        <path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/>\
        <path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/>\
        <path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/>\
        </svg>
        """
      case .fleck:
        """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="174 100 770 770" width="24" height="24"><path fill="#000000" d="M 381.019 851.766 C 407.935 851.118, 434.184 844.645, 460.036 838.111 C 485.889 831.578, 510.786 821.935, 536.134 812.565 C 561.482 803.195, 587.055 792.746, 612.124 781.891 C 637.192 771.035, 661.838 759.158, 686.546 747.432 C 711.254 735.707, 736.170 724.482, 760.373 711.538 C 784.577 698.594, 809.200 685.041, 831.768 669.770 C 854.335 654.498, 878.516 639.935, 895.779 619.909 C 913.041 599.883, 930.919 574.316, 935.342 549.615 C 939.765 524.915, 934.378 494.256, 922.316 471.704 C 910.255 449.152, 884.239 431.287, 862.973 414.304 C 841.708 397.321, 816.956 385.081, 794.726 369.806 C 772.495 354.531, 750.717 339.785, 729.593 322.653 C 708.469 305.521, 687.992 286.362, 667.980 267.014 C 647.968 247.665, 629.532 225.921, 609.523 206.563 C 589.514 187.204, 570.470 165.382, 547.926 150.861 C 525.383 136.340, 499.656 121.452, 474.262 119.438 C 448.869 117.423, 418.862 126.623, 395.564 138.774 C 372.266 150.926, 352.361 172.163, 334.474 192.347 C 316.586 212.531, 302.235 236.443, 288.240 259.876 C 274.245 283.308, 261.724 308.023, 250.503 332.940 C 239.283 357.858, 229.763 383.815, 220.916 409.380 C 212.069 434.945, 203.729 460.383, 197.423 486.329 C 191.117 512.274, 186.142 538.095, 183.080 565.051 C 180.018 592.007, 177.695 620.958, 179.051 648.065 C 180.408 675.171, 182.734 702.648, 191.219 727.690 C 199.704 752.732, 212.076 779.265, 229.964 798.317 C 247.851 817.368, 273.366 833.091, 298.542 841.999 C 323.718 850.907, 354.103 852.414, 381.019 851.766 Z"/></svg>
        """
      case .microsoft, .sentenceTransformers:
        nil
      }
    }
  }

  struct ModelProviderLogoTile: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let provider: ModelLibraryProvider
    var size: CGFloat = 36

    var body: some View {
      let paint = ModelsPaint(theme: theme)
      let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
      let maker = ModelProviderLogo.image(for: provider)
      let large = size >= 44
      let glyph: CGFloat =
        if maker == nil { large ? 22 : 18 }
        else if provider == .fleck { large ? 22 : 16 }
        else { large ? 26 : 20 }
      ZStack {
        shape.fill(paint.tile)
        shape.strokeBorder(paint.tileEdge)
        if let image = maker ?? ModelProviderLogo.filingIcon {
          Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .foregroundStyle(paint.title)
            .frame(width: glyph, height: glyph)
        }
      }
      .frame(width: size, height: size)
      .accessibilityHidden(true)
    }
  }
#endif
