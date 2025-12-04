import Foundation
import Synchronization

print("\n=== V3 ===")

/* Ulemper med V2:
 Containeren er en global singleton. Dersom man vil endre avhengighetene et sted (f.eks. for en spesifikk test)
 så endres den globalt.

 I V3 er containeren en struct med en "task local" shared instanse.
 Det gjør at man kan ha ulike containere for ulike settinger / scopes.
 Siden vi ikke kan oppdatere avhengighetene direkte (structen kan ikke muteres),
 må vi et underliggende globalt oppslagsverk som holder styr på alle avhengighetene til alle containerne.
 */

protocol DependencyKey: Sendable {
    associatedtype Value: Sendable = Self
    static var value: Value { get }
}

// Denne er nå en struct og oppfører seg mer som en verdi (gjør kopiering litt enklere).
struct Container: Sendable {
    // @TaskLocal gjør at man kan endre på en statisk variabel for et gitt scope
    @TaskLocal static var shared = Container()

    /// Dependencies that  are explicitly prepared / added using withDependencies
    private nonisolated(unsafe) var registry = [ObjectIdentifier: any Sendable]()

    /// Dependencies that are not explicitly prepared are (implicitly) constructed and stored in a cache.
    /// This cache can be shared by multiple containers.
    private let cachedDependencies = CachedDependencies()

    // hide init
    private init() {}

    subscript<Key: DependencyKey>(key: Key.Type) -> Key.Value {
        get {
            guard let base = registry[ObjectIdentifier(key)],
                  let dependency = base as? Key.Value else {
                return cachedDependencies.value(key)
            }
            return dependency
        }
        set {
            registry[ObjectIdentifier(key)] = newValue
        }
    }
}

final class CachedDependencies: Sendable {
    private nonisolated(unsafe) var registry = [ObjectIdentifier: any Sendable]()
    private let lock = NSRecursiveLock()

    func value<Key: DependencyKey>(_ key: Key.Type) -> Key.Value {
        let key = ObjectIdentifier(key)
        lock.lock()
        defer { lock.unlock() }
        guard let base = registry[key], let dependency = base as? Key.Value else {
            // dependency not yet instantiated
            let newInstance = Key.value
            registry[key] = newInstance
            return newInstance
        }
        // dependency already instantiated
        return dependency
    }
}

func withDependencies<R>(
    _ updateDependenciesForOperation: (inout Container) -> Void,
    operation: () -> R
) -> R {
    var containerCopy = Container.shared
    updateDependenciesForOperation(&containerCopy)

    // This updates the dependencies for the scope of the operation
    return Container.$shared.withValue(containerCopy) {
        operation()
    }
}

// async version
func withDependencies<R>(
    _ updateDependenciesForOperation: (inout Container) -> Void,
    operation: () async -> R
) async -> R {
    var containerCopy = Container.shared
    updateDependenciesForOperation(&containerCopy)

    // This updates the dependencies for the scope of the operation
    return await Container.$shared.withValue(containerCopy) {
        await operation()
    }
}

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

// ==== Final example ====

struct User {
    let name: String
}

enum AuthenticationState {
    case notLoggedIn
    case loggingIn
    case loggedIn(User)
    case error
}

class AuthenticationManager: @unchecked Sendable {
    nonisolated(unsafe) static var shared = AuthenticationManager()

    private var state = AuthenticationState.notLoggedIn

    func authenticationState() -> AuthenticationState {
        state
    }

    func authenticate(userName: String, password: String) async {
        // Assume this tries to authenticate the user on the backend.
        // Can therefore not be used reliably in tests.
    }
}

// Merk: Dette kunne like gjerne vært en protokoll
struct AuthenticationManaging: Sendable {
    let authenticationState: @Sendable () -> AuthenticationState
}

struct AuthenticationManagingKey: DependencyKey {
    static var value: AuthenticationManaging {
        .init(
            authenticationState: { AuthenticationManager.shared.authenticationState() }
        )
    }
}

extension Container {
    var authenticationManaging: AuthenticationManaging {
        get { self[AuthenticationManagingKey.self] }
        set { self[AuthenticationManagingKey.self] = newValue }
    }
}

class GreetingHelper {
    // eller @Inject(AuthenticationManagingKey.self)
    @Inject(\.authenticationManaging) var authenticationManager

    func showGreeting() -> String {
        switch authenticationManager.authenticationState() {
        case .error, .loggingIn, .notLoggedIn:
            "Velkommen!"
        case let .loggedIn(user):
            "Hei, \(user.name)"
        }
    }
}

func funcTestGreeter() {
    let greeter = GreetingHelper()

    let notLoggedIn = AuthenticationManaging(authenticationState: { .notLoggedIn })
    let loggedIn = AuthenticationManaging(authenticationState: { .loggedIn(User(name: "Nicolas Cage")) })

    withDependencies { container in
        container.authenticationManaging = notLoggedIn
    } operation: {
        print(greeter.showGreeting()) // prints "Velkommen!"
    }

    withDependencies({ container in
        container.authenticationManaging = loggedIn
    }) {
        print(greeter.showGreeting()) // prints "Hei, Nicolas Cage"
    }
}

funcTestGreeter()
