// swift-tools-version:6.0
import PackageDescription

// Prueba en Linux el mismo código que mueve la inteligencia propia en el iPhone.
// Uso: swift run -Xcc -I<llama>/include -Xcc -I<llama>/ggml/include -Xlinker -L<bibliotecas> evaluar <modelo.gguf> <carpeta de evaluacion> <meaning.json>
let package = Package(
    name: "evaluar",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Core")],
    targets: [
        .systemLibrary(name: "llama"),
        .executableTarget(name: "evaluar", dependencies: ["llama", .product(name: "AlfredCore", package: "Core")], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
