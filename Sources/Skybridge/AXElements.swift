import ApplicationServices

/// The elements in a list another app answered with. Swift's own cast to `[AXUIElement]`
/// does not look at what is inside, and the other app decides that, so anything that is not
/// an element is left out here.
func axElements(_ value: CFTypeRef?) -> [AXUIElement]? {
    guard let value, CFGetTypeID(value) == CFArrayGetTypeID(), let list = value as? [AnyObject] else { return nil }
    return list.filter { CFGetTypeID($0) == AXUIElementGetTypeID() }.map { unsafeBitCast($0, to: AXUIElement.self) }
}
