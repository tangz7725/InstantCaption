import Foundation
@main struct Test {
 static func main() throws {
  guard let engine=mt_open("Models/m2m",1,4) else {print(String(cString:mt_error()));exit(1)}
  defer {mt_close(engine)}
  let rows=try String(contentsOfFile:"Tests/Translation/cases.tsv",encoding:.utf8).split(separator:"\n")
  _=mt_translate(engine,"en","Good morning.")
  for _ in 0..<3 {
   for row in rows {
    let cols=row.split(separator:"\t")
    let start=ProcessInfo.processInfo.systemUptime
    guard let result=mt_translate(engine,String(cols[0]),String(cols[1])) else {exit(1)}
    let raw=String(cString:result)
    let output=raw.applyingTransform(StringTransform("Traditional-Simplified"),reverse:false) ?? raw
    print(Int((ProcessInfo.processInfo.systemUptime-start)*1000),output,separator:"\t")
   }
  }
 }
}
