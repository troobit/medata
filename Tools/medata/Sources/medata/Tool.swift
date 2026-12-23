import MedataTools

@main
enum Tool {
    /// In an `async` function the call is to the parser's asynchronous entry point, which can run
    /// an asynchronous command; at the top level of a `main.swift` it is to the synchronous one.
    static func main() async {
        await Medata.main()
    }
}
