import SwiftUI
import SketchLibrary

let coverPalette: [String: Color] = [
    "red": Color(red: 0.75, green: 0.33, blue: 0.25),
    "blue": Color(red: 0.25, green: 0.43, blue: 0.75),
    "green": Color(red: 0.25, green: 0.63, blue: 0.37),
    "yellow": Color(red: 0.85, green: 0.65, blue: 0.13),
    "purple": Color(red: 0.55, green: 0.35, blue: 0.75),
    "gray": Color(white: 0.45),
]

struct NotebookCell: View {
    let notebook: NotebookInfo

    var body: some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 8)
                .fill(coverPalette[notebook.cover] ?? .gray)
                .aspectRatio(3 / 4, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    if notebook.favorite {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    Text(notebook.title)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .padding(8)
                }
            Text(notebook.title)
                .font(.caption)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Notebook \(notebook.title)\(notebook.favorite ? ", favorite" : "")")
    }
}

struct FolderCell: View {
    let folder: FolderInfo

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .resizable().scaledToFit()
                .foregroundStyle(.blue.opacity(0.7))
                .aspectRatio(3 / 4, contentMode: .fit)
                .padding(12)
                .overlay(alignment: .topTrailing) {
                    if folder.favorite {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                            .padding(6)
                    }
                }
            Text(folder.name)
                .font(.caption)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Folder \(folder.name)")
    }
}
