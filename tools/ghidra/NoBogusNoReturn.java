// The "Discovered" non-returning analyzer misjudges CCObject::autorelease here and truncates functions.
import ghidra.app.script.GhidraScript;
public class NoBogusNoReturn extends GhidraScript {
  public void run() throws Exception {
    setAnalysisOption(currentProgram, "Non-Returning Functions - Discovered", "false");
  }
}
