import Foundation
import Synchronization


/* Ulemper med V1:
 - Det er ingen garanti for at instansen har samme type som nøkkelen tilsier
 - fatalError hvis dependencien ikke eksisterer (eventuelt optional city overalt)
 - Risky å bruke dependencien sin type som nøkkel, kan være tvetydig hva nøkkelen skal være når en klasse conformer til en protokoll (eller arver fra en annen klasse).
 -      Bommer man så resulterer det i fatalError.

 V2 fikser dette ved å deklarere en spesifikk nøkkel, og i nøkkelen oppgi hvordan verdien skal konstrueres.
 */

print("\n=== V2 ===")

/// En DependencyKey holder både informasjon om typen til dependencien (Value) og hvordan den skal konstrueres (value).
protocol DependencyKey: Sendable {
    associatedtype Value: Sendable = Self

    static var value: Value { get }
}

final class Container: Sendable {
    static let shared = Container()

    private nonisolated(unsafe) var registry = [ObjectIdentifier: any Sendable]()
    private let lock = NSRecursiveLock()

    private init() {}

    // gjør at vi kan skrive Container.shared[SomeKey.self]
    subscript<Key: DependencyKey>(key: Key.Type) -> Key.Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            guard let base = registry[ObjectIdentifier(key)],
                  let dependency = base as? Key.Value else {
                let value = key.value
                // ObjectIdentifier(key) gjør at vi kan bruke en metatype som nøkkel
                registry[ObjectIdentifier(key)] = value
                return value
            }
            return dependency
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            registry[ObjectIdentifier(key)] = newValue
        }
    }
}

// ==== USAGE 1 ====

final class A: @unchecked Sendable {
    var count = 0

    func increment() {
        count += 1
    }
}

final class B: @unchecked Sendable {
    @Inject(AKey.self) var a

    func printACount() {
        print("A: \(a.count)")
    }

    init() {
        printACount()
    }
}

struct AKey: DependencyKey {
    static var value: A {
        A()
    }
}

struct BKey: DependencyKey {
    static var value: B {
        B()
    }
}

print("Example 1:")
var a: A
var b: B
a = Container.shared[AKey.self]
b = Container.shared[BKey.self]
b.printACount()
a.increment()
b.printACount()
print()

// === Adding dependencies as variables on the container itself ===

extension Container {
    var myA: A {
        get { self[AKey.self] }
        set { self[AKey.self] = newValue }
    }

    var myB: B {
        get { self[BKey.self] }
        set { self[BKey.self] = newValue }
    }
}

// ==== USAGE ====

print("Example 2:")
a = Container.shared.myA
b = Container.shared.myB
b.printACount()
a.increment()
b.printACount()
print()

// ==== Add property wrapper ====

@propertyWrapper struct Inject<Value> {
    let keyPath: KeyPath<Container, Value>

    // @Inject(\.myDependency)
    init(_ keyPath: KeyPath<Container, Value>) {
        self.keyPath = keyPath
    }

    var wrappedValue: Value {
        Container.shared[keyPath: keyPath]
    }
}

// ==== USAGE ====

print("Example 3:")
func ex3() {
    // inject the B dependency using property wrapper
    // (inside a function since property wrappers cannot be used at the top level)
    @Inject(\.myB) var b
    b.printACount()
}

ex3()
Container.shared.myA.increment()
ex3()
print()

// ==== For completeness: Extend property wrapper to support using the Key type directly ====
// Her begynner det å bli litt hårete...

extension Inject {
    // Example: @Inject(MyKey.self)
    init<Key: DependencyKey>(_ key: Key.Type) where Key.Value == Value {
        self.init(
            // construct a KeyPath<Container, Key.Value> from the key
            \Container.[key: HashableType<Key>()]
        )
    }
}

// We need to use types as lookup keys (must be hashable), and we also need to remember the type itself.
// Since ObjectIdentifier(T.self) ignores T in its type, we need a wrapper that "remembers" T (by being generic over T).
private struct HashableType<T>: Hashable, Sendable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        true
        // This is what TCA does and at first glimpse looks wrong to me,
        // but I assume this is correct because we are really checking for equality between the type paramaters.
        // And if you check for equality between two values, their types must necessarily match.
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(T.self))
    }
}

private extension Container {
    subscript<Key: DependencyKey>(key key: HashableType<Key>) -> Key.Value {
        get {
            self[Key.self]
        }
        set {
            self[Key.self] = newValue
        }
    }
}

// ==== USAGE ====

print("Example 3")
func f() {
    @Inject(BKey.self) var b
    b.printACount()
}

f()
Container.shared.myA.increment()
f()
print()
