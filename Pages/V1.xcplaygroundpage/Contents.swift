import Foundation
import Synchronization

/*
 Problem: Hvordan skal klassene/structene i kodebasen få tak i avhengighetene de trenger?

 Tre alle argumentene gjennom som argumenter? Nei.
    - Veldig styrete: A -> B -> C -> D -> E, og E trenger noe fra A.
    - låser klassene mer sammen enn vi ønsker.

 Dagens løsning: Singletons.
    - Løser argument-problemet.
    - Men, låser klassene sammen med avhengighetene sine.
        Hva om man vil bytte ut implementasjonen?
 */

// Naiv fremgangsmåte: et globalt oppslagsverk

final class Container: Sendable {
    static let shared = Container()

    // ObjectIdentifier representerer en type (e.g. MyClass.self eller MyProtocol.self)
    private nonisolated(unsafe) var registry = [ObjectIdentifier: Any]()
    private let lock = NSRecursiveLock()

    private init() {}

    subscript<Value>(type: Value.Type) -> Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            let key = Self.key(type)
            guard let anyValue = registry[Self.key(type)] else {
                fatalError("Service has not yet been registered.")
            }
            guard let value = anyValue as? Value else {
                fatalError(
                    "The service registered at key \(key) has incorrect type: \(String(describing: anyValue))."
                )
            }
            return value
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            let key = Self.key(type)
            registry[key] = newValue
        }
    }

    private static func key(_ type: (some Any).Type) -> ObjectIdentifier {
        // f.eks. ObjectIdentifier(MyClass.self)
        ObjectIdentifier(type)
    }
}

// ======= USAGE ==========

protocol MyProtocol {
    var x: Int { get }
}

class MyClass: MyProtocol {
    let x = 69
}


Container.shared[MyProtocol.self] = MyClass()

let myClass = Container.shared[MyProtocol.self]
print(myClass.x)

// ======= Add property wrapper ======

@propertyWrapper struct Inject<Service> {
    let type: Service.Type

    init(_ type: Service.Type) {
        self.type = type
    }

    var wrappedValue: Service {
        Container.shared[type]
    }
}

class A {
    let value = "Value from a"
}

class B {
    @Inject(A.self) var a

    func f() {
        print(a.value)
    }

    init() {
        // OBS: fatal error:
//         print(a.value)
    }
}

Container.shared[B.self] = B() // merk at dette kan gjøres før A
Container.shared[A.self] = A()

func f() {
    @Inject(B.self) var b
    b.f()
}

f()
