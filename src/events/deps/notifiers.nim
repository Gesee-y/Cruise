import plugins
import std/[syncio, assertions]

proc createNotifier(buf: var NifBuilder, n: NifCursor) =
  var constr = firstChild(n)
  skip constr # Skip plugin name
  var obj = firstChild(constr)
  var obj2 = obj
  skip obj2
  var procConstr = obj
  skip procConstr
  var pc = procConstr
  buf.withTree StmtsS, n.info:
    buf.withTree GvarS, n.info:
      buf.addSymDef(obj.identText & ".0", n.info)
      skip obj
      buf.addEmptyNode2()

      # Creating the type instance
      buf.withTree AtX, n.info:
        buf.addIdent("Notifier")
        buf.withTree TupleT, n.info:
          while obj.hasMore:
            buf.takeTree obj
        buf.withTree CmdX, n.info:
          buf.withTree NilU, n.info:
            discard
          buf.withTree ProctypeT, procConstr.info:
            buf.addEmptyNode4()
            buf.withTree ParamsU, procConstr.info:
              while procConstr.hasMore:
                buf.withTree ParamU, procConstr.info:
                  var kv = firstChild(procConstr)
                  buf.takeTree kv
                  buf.addEmptyNode2()
                  buf.takeTree kv
                  buf.addEmptyNode()
                  skip procConstr
            buf.addEmptyNode()
            buf.withTree PragmasU, procConstr.info:
              buf.addIdent("closure")

            buf.addEmptyNode2()

      buf.withTree CallX, n.info:
        buf.withTree AtX, n.info:
          buf.addIdent("newNotifier")
          buf.withTree TupleT, n.info:
            while obj2.hasMore:
              buf.takeTree obj2

          buf.withTree CmdX, n.info:
            buf.withTree NilU, n.info:
              discard
            buf.withTree ProctypeT, pc.info:
              buf.addEmptyNode4()
              buf.withTree ParamsU, pc.info:
                while pc.hasMore:
                  buf.withTree ParamU, pc.info:
                    var kv = firstChild(pc)
                    buf.takeTree kv
                    buf.addEmptyNode2()
                    buf.takeTree kv
                    buf.addEmptyNode()
                    skip pc

              buf.addEmptyNode()
              buf.withTree PragmasU, pc.info:
                buf.addIdent("closure")

              buf.addEmptyNode2()

  echo buf.renderTree

proc destructureCall(buf: var NifBuilder, n: NifCursor) =
  discard

proc destructureCallRet(buf: var NifBuilder, n: NifCursor) =
  discard

template checkError(buf: var NifBuilder, cond: bool, msg: string, at: NifCursor) =
  if not cond:
    buf.addTree errorTree(msg, at)

proc tr(n: NifCursor): NifBuilder =
  result = createTree()
  let name = pluginName(n)
  echo name
  echo n.renderNode

  if name == "notifier":
    result.createNotifier(n)
  elif name == "destructuredCall":
    result.destructureCall(n)
  elif name == "destructuredCallRet":
    result.destructureCallRet(n)
  else:
    result.checkError false, "Unknown plugin call: `" & $name & "`.", n

saveTree tr(loadPluginInput())