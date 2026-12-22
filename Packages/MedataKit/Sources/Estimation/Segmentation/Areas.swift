/// The connected areas of an image's pixels that `member` accepts, 8-connected, numbered in the
/// row-major order of their first pixels.
struct Areas {
    let size: PixelSize
    /// Each pixel's area, or −1 for a pixel in none.
    private(set) var label: [Int32]
    /// Each area's pixels as row-major indices, its first pixel in row-major order first.
    private(set) var pixels: [[Int]] = []

    init(size: PixelSize, member: (Int) -> Bool) {
        self.size = size
        label = Array(repeating: -1, count: size.count)
        var stack: [Int] = []
        for start in 0..<size.count where label[start] < 0 && member(start) {
            let area = Int32(pixels.count)
            var found = [start]
            label[start] = area
            stack.append(start)
            while let pixel = stack.popLast() {
                let (x, y) = (pixel % size.width, pixel / size.width)
                for ny in max(0, y - 1)...min(size.height - 1, y + 1) {
                    for nx in max(0, x - 1)...min(size.width - 1, x + 1) {
                        let neighbour = ny * size.width + nx
                        if label[neighbour] < 0, member(neighbour) {
                            label[neighbour] = area
                            found.append(neighbour)
                            stack.append(neighbour)
                        }
                    }
                }
            }
            pixels.append(found)
        }
    }
}
