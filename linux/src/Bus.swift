import CSystem

// The desktop's message bus, for simple questions with one answer.
final class Bus {
    enum Argument { case text(String), number(UInt32) }

    private let connection: OpaquePointer

    init() throws {
        guard let connection = dbus_bus_get(DBUS_BUS_SESSION, nil) else { throw Failure("Cannot reach the desktop's message bus") }
        self.connection = connection
    }

    var isConnected: Bool { dbus_connection_get_is_connected(connection) != 0 }

    // Whether this is now the only program with the name.
    func take(_ name: String) -> Bool {
        dbus_bus_request_name(connection, name, UInt32(DBUS_NAME_FLAG_DO_NOT_QUEUE), nil) == DBUS_REQUEST_NAME_REPLY_PRIMARY_OWNER
    }

    // The first value of the answer, or nil if there is none.
    func ask(_ service: String, _ path: String, _ interface: String, _ method: String, _ argument: Argument? = nil) -> UInt64? {
        guard let message = dbus_message_new_method_call(service, path, interface, method) else { return nil }
        defer { dbus_message_unref(message) }
        dbus_message_set_auto_start(message, 0)   // only ask what is already running
        var iterator = DBusMessageIter()
        dbus_message_iter_init_append(message, &iterator)
        switch argument {
        case .text(let text)?:
            _ = text.withCString { pointer in
                withUnsafePointer(to: pointer) { dbus_message_iter_append_basic(&iterator, Self.kind("s"), $0) }
            }
        case .number(var number)?: dbus_message_iter_append_basic(&iterator, Self.kind("u"), &number)
        case nil: break
        }
        guard let reply = dbus_connection_send_with_reply_and_block(connection, message, 2000, nil) else { return nil }
        defer { dbus_message_unref(reply) }
        guard dbus_message_iter_init(reply, &iterator) != 0 else { return nil }
        switch dbus_message_iter_get_arg_type(&iterator) {
        case Self.kind("t"):
            var value: UInt64 = 0
            dbus_message_iter_get_basic(&iterator, &value)
            return value
        case Self.kind("u"), Self.kind("b"):
            var value: UInt32 = 0
            dbus_message_iter_get_basic(&iterator, &value)
            return UInt64(value)
        default: return nil
        }
    }

    private static func kind(_ letter: Unicode.Scalar) -> Int32 { Int32(letter.value) }
}
