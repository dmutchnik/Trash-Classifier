import SwiftUI
import Vision
import CoreML
import UIKit

// 👇 Change this to your generated Core ML class name if needed.
typealias ModelWrapper = TrashClassifier  // or: TrashClassifierV2

struct ClassificationResult: Identifiable, Hashable {
    let id = UUID()
    let image: UIImage
    let label: String
    let confidence: Double
    let rule: String

    var displayText: String {
        "\(label.capitalized): \(Int(confidence * 100))% - \(rule)"
    }
}

struct ContentView: View {
    @State private var showSourceSheet = false
    @State private var showCamera = false
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false

    @State private var image: UIImage?
    @State private var predictionText = "Choose a source to classify"

    @State private var isClassifying = false
    @State private var isDropTargeted = false
    @State private var showRulesSheet = false

    @State private var lastLabel: String?
    @State private var lastConfidence: Double?
    @State private var lastRule: String?

    @State private var results: [ClassificationResult] = []
    @State private var showCopiedBanner = false

    // Disposal mapping (adjust to Champaign specifics)
    private let rules: [String: String] = [
        "metal": "Recycle",
        "plastic": "Recycle",
        "paper": "Recycle",
        "cardboard": "Recycle",
        "glass": "Drop-off only",
        "trash": "Landfill"
    ]

    // Class labels in the SAME order as training output (ImageFolder is usually alphabetical)
    private let classes = ["cardboard","glass","metal","paper","plastic","trash"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Image / Drop target area
                    ZStack(alignment: .center) {
                        Group {
                            if let image = image {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 340)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(alignment: .topTrailing) {
                                        if let rule = lastRule {
                                            Text(rule)
                                                .font(.caption.weight(.semibold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(colorForRule(rule).opacity(0.15))
                                                .foregroundStyle(colorForRule(rule))
                                                .clipShape(Capsule())
                                                .padding(10)
                                                .accessibilityLabel("Disposal guidance: \(rule)")
                                        }
                                    }
                                    .shadow(radius: 4)
                            } else {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.gray.opacity(0.08))
                                    .frame(height: 240)
                                    .overlay(
                                        VStack(spacing: 8) {
                                            Image(systemName: "photo.on.rectangle.angled")
                                                .font(.system(size: 36, weight: .medium))
                                                .foregroundStyle(.secondary)
                                            Text("Drop an image here or choose a source")
                                                .font(.callout)
                                                .foregroundStyle(.secondary)
                                        }
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(isDropTargeted ? Color.accentColor : Color.gray.opacity(0.2), style: StrokeStyle(lineWidth: 2, dash: [8]))
                                    )
                                    .accessibilityLabel("No image selected")
                            }
                        }

                        if isClassifying {
                            ZStack {
                                VisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                VStack(spacing: 10) {
                                    ProgressView()
                                    Text("Classifying…")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxHeight: 340)
                            .transition(.opacity)
                            .accessibilityLabel("Classifying in progress")
                        }
                    }
                    .onDrop(of: ["public.image"], isTargeted: $isDropTargeted) { providers in
                        handleDrop(providers: providers)
                    }

                    // Result card
                    if let label = lastLabel, let conf = lastConfidence, let rule = lastRule {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("\(emojiForLabel(label)) \(label.capitalized)")
                                    .font(.title3.weight(.semibold))
                                Spacer()
                                Text(rule)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(colorForRule(rule).opacity(0.15))
                                    .foregroundStyle(colorForRule(rule))
                                    .clipShape(Capsule())
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: conf)
                                    .tint(colorForRule(rule))
                                Text("Confidence: \(Int(conf * 100))%")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Confidence \(Int(conf * 100)) percent")
                            }

                            Text(predictionText)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("\(predictionText)")

                            HStack(spacing: 10) {
                                Button {
                                    showSourceSheet = true
                                } label: {
                                    Label("Classify Another", systemImage: "plus")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)

                                if lastLabel != nil {
                                    Button {
                                        copyResultToClipboard()
                                    } label: {
                                        Label("Copy", systemImage: "doc.on.doc")
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemBackground)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.gray.opacity(0.12), lineWidth: 1)
                        )
                        .accessibilityElement(children: .combine)
                    }

                    // Primary action when no result
                    if lastLabel == nil {
                        Button {
                            showSourceSheet = true
                        } label: {
                            Text("Choose Photo…")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityLabel("Choose a photo to classify")
                    }

                    // Recent results carousel
                    if !results.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Recent")
                                    .font(.headline)
                                Spacer()
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(results) { item in
                                        VStack(alignment: .leading, spacing: 6) {
                                            Image(uiImage: item.image)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 120, height: 90)
                                                .clipped()
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            HStack {
                                                Text(item.label.capitalized)
                                                    .font(.caption)
                                                    .lineLimit(1)
                                                Spacer()
                                                Text("\(Int(item.confidence * 100))%")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                            Text(item.rule)
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(colorForRule(item.rule).opacity(0.12))
                                                .foregroundStyle(colorForRule(item.rule))
                                                .clipShape(Capsule())
                                        }
                                        .frame(width: 130)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            // Restore selection
                                            self.image = item.image
                                            self.lastLabel = item.label
                                            self.lastConfidence = item.confidence
                                            self.lastRule = item.rule
                                            self.predictionText = item.displayText
                                        }
                                        .contextMenu {
                                            Button {
                                                classify(image: item.image)
                                            } label: {
                                                Label("Reclassify", systemImage: "arrow.triangle.2.circlepath")
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Trash Classifier")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showRulesSheet = true
                    } label: {
                        Label("Rules", systemImage: "info.circle")
                    }
                    .accessibilityLabel("Show disposal rules")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if image != nil {
                        Button {
                            withAnimation {
                                image = nil
                                lastLabel = nil
                                lastConfidence = nil
                                lastRule = nil
                                predictionText = "Choose a source to classify"
                            }
                        } label: {
                            Label("Clear", systemImage: "xmark.circle")
                        }
                        .accessibilityLabel("Clear image and result")
                    }
                    Button {
                        showSourceSheet = true
                    } label: {
                        Label("Choose", systemImage: "plus")
                    }
                    .accessibilityLabel("Choose photo source")
                }
            }
            .confirmationDialog("Select Source", isPresented: $showSourceSheet, titleVisibility: .visible) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take Photo") { showCamera = true }
                }
                Button("Photo Library") { showPhotoPicker = true }
                Button("Files") { showFilePicker = true }
                Button("Cancel", role: .cancel) { }
            }
            .sheet(isPresented: $showCamera) {
                CameraPicker { uiImage in
                    self.image = uiImage
                    classify(image: uiImage)
                }
            }
            .sheet(isPresented: $showPhotoPicker) {
                PhotoLibraryPicker { uiImage in
                    guard let uiImage = uiImage else { return }
                    self.image = uiImage
                    classify(image: uiImage)
                }
            }
            .sheet(isPresented: $showFilePicker) {
                FileImagePicker { uiImage in
                    guard let uiImage = uiImage else { return }
                    self.image = uiImage
                    classify(image: uiImage)
                }
            }
            .sheet(isPresented: $showRulesSheet) {
                RulesView(rules: rules)
            }
            .overlay(alignment: .top) {
                if showCopiedBanner {
                    Text("Copied to Clipboard")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.thinMaterial)
                        .clipShape(Capsule())
                        .padding(.top, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
    }

    // MARK: - Core ML Classification

    private func classify(image: UIImage) {
        isClassifying = true
        guard let cgImage = image.cgImage else {
            predictionText = "Could not read image"
            isClassifying = false
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }

        // Simulator: CPU only (stability). Device: full acceleration.
        let config = MLModelConfiguration()
        #if targetEnvironment(simulator)
        config.computeUnits = .cpuOnly
        #else
        config.computeUnits = .all
        #endif

        guard let coreMLModel = try? ModelWrapper(configuration: config).model,
              let vnModel = try? VNCoreMLModel(for: coreMLModel) else {
            predictionText = "Failed to load ML model"
            isClassifying = false
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }

        let request = VNCoreMLRequest(model: vnModel) { req, err in
            if let err = err {
                DispatchQueue.main.async {
                    self.predictionText = "Vision error: \(err.localizedDescription)"
                    self.isClassifying = false
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
                return
            }

            // Preferred path: classifier observations (after re-export with labels).
            if let classifications = req.results as? [VNClassificationObservation],
               let top = classifications.first {
                let label = top.identifier
                let conf  = Double(top.confidence)
                let rule  = self.rules[label] ?? "Unknown"
                DispatchQueue.main.async {
                    let pretty = label.capitalized
                    self.lastLabel = label
                    self.lastConfidence = conf
                    self.lastRule = rule
                    self.predictionText = "\(pretty): \(Int(conf * 100))% - \(rule)"
                    self.isClassifying = false
                    self.addResult(image: image, label: label, confidence: conf, rule: rule)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                return
            }

            // Fallback: FeatureValue observations.
            if let fvResults = req.results as? [VNCoreMLFeatureValueObservation] {
                var predictedLabel: String?
                var probabilities: [String: Double] = [:]

                for obs in fvResults {
                    let fv = obs.featureValue
                    switch fv.type {
                    case .string:
                        // ✅ FIX: no optional binding; assign directly
                        predictedLabel = fv.stringValue
                    case .dictionary:
                        let dict = fv.dictionaryValue  // non-optional when type == .dictionary
                        // dictionaryValue is [AnyHashable: NSNumber]
                        for (k, v) in dict {
                            if let key = k as? String { probabilities[key] = v.doubleValue }
                        }
                    case .multiArray:
                        if let a = fv.multiArrayValue {
                            // logits -> softmax
                            let (idx, prob) = self.argmaxSoftmax(a)
                            if idx >= 0 && idx < self.classes.count {
                                let lbl = self.classes[idx]
                                probabilities[lbl] = Double(prob)
                                predictedLabel = predictedLabel ?? lbl
                            }
                        }
                    default:
                        break
                    }
                }

                // Choose best (prefer explicit predictedLabel if it has a prob)
                let best: (String, Double)?
                if let pl = predictedLabel, let p = probabilities[pl] {
                    best = (pl, p)
                } else if let (k, v) = probabilities.max(by: { $0.value < $1.value }) {
                    best = (k, v)
                } else if let pl = predictedLabel {
                    best = (pl, 1.0)
                } else {
                    best = nil
                }

                DispatchQueue.main.async {
                    if let (lab, conf) = best {
                        let rule = self.rules[lab] ?? "Unknown"
                        let pretty = lab.capitalized
                        self.lastLabel = lab
                        self.lastConfidence = conf
                        self.lastRule = rule
                        self.predictionText = "\(pretty): \(Int(conf * 100))% - \(rule)"
                        self.addResult(image: image, label: lab, confidence: conf, rule: rule)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } else {
                        self.predictionText = "No usable results"
                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    }
                    self.isClassifying = false
                }
                return
            }

            DispatchQueue.main.async { self.predictionText = "No result" }
        }

        request.imageCropAndScaleOption = .centerCrop

        // If you want EXIF-aware orientation, map it here; using .up keeps it simple:
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up)
        do {
            try handler.perform([request])
        } catch {
            self.predictionText = "Handler error: \(error.localizedDescription)"
            self.isClassifying = false
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    // MARK: - Logits helper

    private func argmaxSoftmax(_ a: MLMultiArray) -> (Int, Float) {
        var maxIdx = -1
        var maxLogit = -Double.greatestFiniteMagnitude
        var logits = [Double](repeating: 0, count: a.count)
        for i in 0..<a.count {
            let v = a[i].doubleValue
            logits[i] = v
            if v > maxLogit { maxLogit = v; maxIdx = i }
        }
        // numerically stable softmax
        let exps = logits.map { exp($0 - maxLogit) }
        let sum = exps.reduce(0, +)
        let probs = exps.map { $0 / sum }
        let p = (maxIdx >= 0) ? Float(probs[maxIdx]) : 0.0
        return (maxIdx, p)
    }

    // MARK: - Helpers & UI Utilities

    private func addResult(image: UIImage, label: String, confidence: Double, rule: String) {
        // Store a small thumbnail to keep memory in check
        let thumb = getThumbnail(from: image)
        let item = ClassificationResult(image: thumb, label: label, confidence: confidence, rule: rule)
        if let first = results.first, first.image.pngData() == item.image.pngData(), first.label == item.label {
            // Avoid duplicate push if same as last
        } else {
            results.insert(item, at: 0)
            if results.count > 12 { results.removeLast(results.count - 12) }
        }
    }

    private func colorForRule(_ rule: String) -> Color {
        switch rule.lowercased() {
        case "recycle": return .green
        case "drop-off only", "drop off", "drop-off": return .blue
        case "landfill", "trash": return .red
        default: return .gray
        }
    }

    private func emojiForLabel(_ label: String) -> String {
        switch label.lowercased() {
        case "plastic": return "🧴"
        case "paper": return "📄"
        case "cardboard": return "📦"
        case "metal": return "🍾"
        case "glass": return "🧪"
        case "trash": return "🗑️"
        default: return "♻️"
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier("public.image") {
                provider.loadDataRepresentation(forTypeIdentifier: "public.image") { data, _ in
                    guard let data = data, let uiImage = UIImage(data: data) else { return }
                    DispatchQueue.main.async {
                        self.image = uiImage
                        self.classify(image: uiImage)
                    }
                }
                return true
            }
        }
        return false
    }

    private func getThumbnail(from image: UIImage, maxDimension: CGFloat = 300) -> UIImage {
        let size = image.size
        let scale = min(maxDimension / max(size.width, size.height), 1)
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    private func copyResultToClipboard() {
        UIPasteboard.general.string = predictionText
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            showCopiedBanner = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation(.easeOut) { showCopiedBanner = false }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

// MARK: - UIKit Blur Wrapper
struct VisualEffectView: UIViewRepresentable {
    var effect: UIVisualEffect?
    func makeUIView(context: Context) -> UIVisualEffectView { UIVisualEffectView(effect: effect) }
    func updateUIView(_ uiView: UIVisualEffectView, context: Context) { uiView.effect = effect }
}

// MARK: - Rules Sheet
struct RulesView: View {
    let rules: [String: String]

    var body: some View {
        NavigationStack {
            List {
                ForEach(groupedRules.keys.sorted(), id: \.self) { category in
                    Section(header: Text(category)) {
                        ForEach(groupedRules[category]!.sorted(), id: \.self) { item in
                            HStack {
                                Text(item.capitalized)
                                Spacer()
                                Text(category)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.gray.opacity(0.12))
                                    .clipShape(Capsule())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Disposal Rules")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }

    @Environment(\.dismiss) private var dismiss

    private var groupedRules: [String: [String]] {
        var dict: [String: [String]] = [:]
        for (k, v) in rules { dict[v, default: []].append(k) }
        return dict
    }
}
