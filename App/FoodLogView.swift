import AVFoundation
import PhotosUI
import SwiftUI

struct FoodLogView: View {
    let log: (MacroGrams) -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState private var camera = false
    @ViewState private var selection: PhotosPickerItem?
    @ViewState private var photo: UIImage?
    @ViewState private var fields = MacroFields()
    @ViewState private var servings = "1"
    @ViewState private var status = ""
    @ViewState private var busy = false

    var body: some View {
        Form {
            Section("Nutrition Facts") {
                Button { Task { await openCamera() } } label: {
                    Label("Take a photo", systemImage: "camera")
                }
                PhotosPicker(selection: $selection, matching: .images) {
                    Label("Choose a label photo", systemImage: "photo")
                }
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFit()
                        .frame(maxHeight: 240).accessibilityLabel("Photographed nutrition label")
                }
                if busy { ProgressView("Reading label…") }
                if !status.isEmpty { Text(status).font(.footnote) }
            }
            .disabled(busy)
            Section("Confirm your portion") {
                MacroFieldsView(fields: $fields)
                field("Servings consumed", value: $servings)
                if let servings = number(servings), let total = fields.macros?.portion(servings) {
                    Text(total.description).font(.footnote)
                    Button("Log food") { log(total); dismiss() }
                        .disabled(busy)
                }
            }
        }
        .navigationTitle("Log food")
        .sheet(isPresented: $camera) {
            LabelCamera { image in
                camera = false
                if let image { Task { await scan(image) } }
            }.ignoresSafeArea()
        }
        .task(id: selection) {
            guard let selection else { return }
            busy = true
            if let data = try? await selection.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                await scan(image)
            } else {
                fields = MacroFields(); photo = nil; status = "Couldn’t load this photo. Choose another label."
                busy = false
            }
        }
    }

    private func field(_ label: String, value: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(label, text: value).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        }
    }

    private func number(_ text: String) -> Double? { try? Double(text, format: .number) }

    @MainActor private func openCamera() async {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            status = "Camera unavailable. Choose a label photo."
            return
        }
        if await AVCaptureDevice.requestAccess(for: .video) { camera = true }
        else { status = "Allow camera access in Settings or choose a label photo." }
    }

    @MainActor private func scan(_ image: UIImage) async {
        busy = true
        fields = MacroFields()
        servings = "1"
        photo = image
        let result = await Task.detached(priority: .userInitiated) {
            guard let data = image.jpegData(compressionQuality: 0.9) else { return nil as MacroGrams? }
            return try? NutritionLabel.estimate(from: data)
        }.value
        if let result {
            fields = MacroFields(result)
            status = "Check the grams and serving size below. Fill in any missing macros from your label."
        } else {
            status = "Couldn’t read the macros per serving. Enter the grams from your label or retake the photo."
        }
        busy = false
    }
}

struct MacroFields {
    var protein: String
    var carbs: String
    var fat: String

    init(_ values: MacroGrams = MacroGrams()) {
        protein = values.protein?.formatted() ?? ""
        carbs = values.carbs?.formatted() ?? ""
        fat = values.fat?.formatted() ?? ""
    }

    var macros: MacroGrams? {
        let text = [protein, carbs, fat].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let values = text.map { try? Double($0, format: .number, lenient: false) }
        guard zip(text, values).allSatisfy({ $0.0.isEmpty || $0.1 != nil }) else { return nil }
        let result = MacroGrams(protein: values[0], carbs: values[1], fat: values[2])
        return result.valid ? result : nil
    }
}

struct MacroFieldsView: View {
    @Binding var fields: MacroFields

    var body: some View {
        field("Protein (g)", $fields.protein)
        field("Total carbs (g)", $fields.carbs)
        field("Total fat (g)", $fields.fat)
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField("Per serving", text: text).accessibilityIdentifier(title)
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        }
    }
}

private struct LabelCamera: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void
        init(_ finish: @escaping (UIImage?) -> Void) { self.finish = finish }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }
    }
}
