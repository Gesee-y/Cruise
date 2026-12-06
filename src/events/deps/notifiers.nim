import plugins
import std/[syncio, assertions]

proc createNotifier(buf: var NifBuilder, n: NifCursor) =
  var constr = firstChild(n)
  skip constr # Skip plugin name
  var procConstr = constr
  buf.withTree StmtsS, n.info:
    buf.withTree CallX, n.info:
      buf.withTree AtX, n.info:
        buf.withTree TupleT, n.info:
          while constr.hasMore:
            buf.takeTree constr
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
          buf.withTree PragmasU, procConstr.info:
            buf.addIdent("closure")

          buf.addEmptyNode2()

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