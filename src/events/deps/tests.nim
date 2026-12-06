template notifier(body: untyped) {.plugin: "notifiers".}

notifier messageReceived(msg: string)
notifier var messageReceived = newNotifier[(msg: string), proc(msg: string) {.closure.}]()