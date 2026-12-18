// Exports the game's own functions (namespace imf, AnthillMainLoop) of the current program:
// decompiled C into <out>/game.c and disassembly into <out>/game.asm. Adapted from the 9 Heroes
// project's ExportAll.java (copied, not shared), limited to the game code: the Godot engine around it
// is thousands of functions the port never needs.
import ghidra.app.script.GhidraScript;
import ghidra.app.decompiler.*;
import ghidra.program.model.listing.*;
import java.io.*;
public class ExportGame extends GhidraScript {
  public void run() throws Exception {
    File out = new File(getScriptArgs()[0]); out.mkdirs();
    DecompInterface d = new DecompInterface(); d.openProgram(currentProgram);
    PrintWriter c = new PrintWriter(new File(out, "game.c"), "UTF-8");
    PrintWriter a = new PrintWriter(new File(out, "game.asm"), "UTF-8");
    int n=0, bad=0;
    for (Function f : currentProgram.getFunctionManager().getFunctions(true)) {
      if (monitor.isCancelled()) break;
      String name = f.getName(true);
      if (!(name.startsWith("imf::") || name.startsWith("AnthillMainLoop::"))) continue;
      String h = "//==== " + f.getEntryPoint() + " " + name;
      a.println(h);
      for (Instruction i : currentProgram.getListing().getInstructions(f.getBody(), true))
        a.println(i.getAddress()+"  "+i);
      DecompileResults r = d.decompileFunction(f, 120, monitor);
      c.println(h);
      if (r.decompileCompleted()) c.println(r.getDecompiledFunction().getC());
      else { bad++; c.println("// DECOMPILE FAILED " + r.getErrorMessage()); }
      n++;
    }
    c.close(); a.close(); println("EXPORTED " + n + " failed " + bad);
  }
}
