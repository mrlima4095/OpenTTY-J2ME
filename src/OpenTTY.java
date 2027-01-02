import javax.microedition.lcdui.*;
import javax.microedition.midlet.MIDlet;
import javax.microedition.media.control.*;
import javax.microedition.io.file.*;
import javax.microedition.media.*;
import javax.microedition.rms.*;
import javax.microedition.io.*;
import java.util.*;
import java.io.*;
// |
public class OpenTTY extends MIDlet implements CommandListener {
    public static final boolean ELF_LITE = false;
    // Behavior Settings
    public long uptime = System.currentTimeMillis();
    public boolean useCache = true, debug = false;
    // |
    // System Objects
    public int lastID = 1000, lastPID = 1, memory_size = 512;
    public Random random = new Random();
    public Runtime runtime = Runtime.getRuntime();
    public Object shell = null;
    // |
    public Hashtable fs = new Hashtable(), sys = new Hashtable(), exited = new Hashtable(), tmp = new Hashtable(), cacheLua = new Hashtable(), graphics = new Hashtable(), servers = new Hashtable(), globals = new Hashtable(), passwdEntries = new Hashtable(), permEntries = new Hashtable();
    // |
    public String username = loadRMS("OpenRMS", 1), build = "2027-27.1.1-05x07", chroot = "";
    public static String passwd() { return loadRMS("OpenRMS", 2); }
    public static boolean passwd(String query) { return query != null && String.valueOf(query.hashCode()).equals(loadRMS("OpenRMS", 2)); }
    //
    // MIDlet
    // | Triggers
    public void startApp() { if (sys.containsKey("1")) { } else { Boot(); } }
    public void pauseApp() { }
    public void destroyApp(boolean unconditional) { notifyDestroyed(); }
    // | Setup
    // Boot Config -> Create Credentials -> Device Name -> Mirrors Config
    public boolean Setup() {
        boolean user = username.equals(""), password = passwd().equals(""), needHost = isEmpty("/etc/hostname"), needMirror = isEmpty("/etc/mirror"), needBoot = isEmpty("/boot/grub.cfg");

        if (needBoot) { SetupBoot(user || password || needHost || needMirror); return true; }
        else if (user || password) { SetupCredentials(false, needHost || needMirror); return true; }
        else if (needHost) { DeviceName(false, needMirror); return true; }
        else if (needMirror) { SetupMirror(false); return true; }

        return false;
    } 
    public void SetupBoot(boolean canForward) {
        List boot = new List("Config. OpenTTY", List.IMPLICIT);
        String cfg = read("/boot/grub.cfg", globals);

        bootEntries = new Vector();
        if (cfg == null || cfg.length() == 0) {
            Hashtable def = new Hashtable();
            def.put("title", "OpenTTY"); def.put("root", "/"); def.put("init", "/bin/init");
            bootEntries.addElement(def);
        }
        else {
            String[] lines = split(cfg, '\n');
            Hashtable cur = null;
            for (int i = 0; i < lines.length; i++) {
                String line = lines[i].trim();
                if (line.length() == 0 || line.startsWith("#") || line.startsWith("set ")) { continue; }

                if (line.startsWith("menuentry")) {
                    int q1 = line.indexOf('"'), q2 = q1 >= 0 ? line.indexOf('"', q1 + 1) : -1;
                    cur = new Hashtable();
                    cur.put("title", q1 >= 0 && q2 > q1 ? line.substring(q1 + 1, q2) : "OpenTTY");
                    cur.put("root", "/");
                    cur.put("init", "/bin/init");
                    bootEntries.addElement(cur);
                }
                else if (cur != null) {
                    if (line.equals("}")) { cur = null; continue; }
                    int eq = line.indexOf('=');
                    if (eq > 0) {
                        String key = line.substring(0, eq).trim(), val = replace(line.substring(eq + 1).trim(), "\"", "");
                        if (key.equals("root")) { cur.put("root", val.length() == 0 ? "/" : val); }
                        else if (key.equals("init")) { cur.put("init", val.length() == 0 ? "/bin/init" : val); }
                    }
                }
            }
        }

        for (int i = 0; i < bootEntries.size(); i++) {
            Hashtable e = (Hashtable) bootEntries.elementAt(i);
            boot.append((String) e.get("title"), null);
        }
        boot.addCommand(new Command(canForward ? "Next" : "Finish", Command.OK, 1));
        boot.addCommand(new Command("New", Command.SCREEN, 2));
        boot.addCommand(new Command("Remove", Command.SCREEN, 3));
        boot.addCommand(new Command("Manual Edit", Command.SCREEN, 4));
        boot.addCommand(new Command("Exit", Command.SCREEN, 5));
        boot.setCommandListener(this);
        display.setCurrent(boot);

        graphics.put("boot", boot);
    }
    public void SetupCredentials(boolean canBack, boolean canForward) {
        if (graphics.get("credentials") != null) { display.setCurrent((Form) graphics.get("credentials")); }
        else {
            boolean user = username.equals(""), password = passwd().equals("");
            Form register = new Form("Credentials");
            register.append(env(":: Create " + (user && password ? "your credentials (user and password)" : user ? "an username" : "a password") + " to your account"));
            if (user) { register.append(new TextField("Username", "", 256, TextField.ANY)); }
            if (password) { register.append(new TextField("Password", "", 256, TextField.ANY | TextField.PASSWORD)); }
            register.addCommand(new Command(canForward ? "Next" : "Finish", Command.OK, 1));
            if (canBack) { register.addCommand(new Command("Back", Command.SCREEN, 2)); } 
            register.addCommand(new Command("Exit", Command.SCREEN, 2));
            register.setCommandListener(this);
            display.setCurrent(register);

            graphics.put("credentials", register);
        }
    }
    public void DeviceName(boolean canBack, boolean canForward) { 
        if (graphics.get("hostname") != null) { display.setCurrent((TextBox) graphics.get("hostname")); }
        else {
            TextBox host = new TextBox("Device Name", "localhost", 32, TextField.ANY); 
            host.addCommand(new Command(canForward? "Next" : "Finish", Command.OK, 1));
            if (canBack) { host.addCommand(new Command("Back", Command.SCREEN, 2)); } 
            host.addCommand(new Command("Exit", Command.SCREEN, 2)); 
            host.setCommandListener(this); 
            display.setCurrent(host); graphics.put("hostname", host);
        }
    }
    public void SetupMirror(boolean canBack) {
        if (graphics.get("mirrors") != null) { display.setCurrent((List) graphics.get("mirrors")); }
        else {
            List mirrors = new List("Set mirrors", List.IMPLICIT);
            mirrors.append("opentty.fun [default]", null);
            mirrors.append("github.com [direct - requires TLS support]", null);

            mirrors.addCommand(new Command("Select", Command.OK, 1));
            if (canBack) { mirrors.addCommand(new Command("Back", Command.SCREEN, 2)); }
            mirrors.addCommand(new Command("Exit", Command.SCREEN, 2));
            mirrors.setCommandListener(this);
            display.setCurrent(mirrors);
            graphics.put("mirrors", mirrors);
        }
    }
    public void SetupFinished() {
        Form screen = new Form("OpenTTY " + getAppProperty("MIDlet-Version"));
        screen.append("Setup complete!\n\nEverything is configured and ready. Exit and open OpenTTY again to enter your shell.");
        screen.addCommand(new Command("Exit", Command.EXIT, 1));
        screen.setCommandListener(this);
        display.setCurrent(screen);
    }
    // | Boot Menu
    public Vector bootEntries = null;

    public int countbootEntries(String cfg) { int count = 0, at = 0; if (cfg == null) { return 0; } while ((at = cfg.indexOf("menuentry", at)) >= 0) { count++; at += 9; } return count; }
    public Hashtable parseBootEntry(String cfg) {
        String title = null, root = null, init = null;
        if (cfg != null) {
            int m = cfg.indexOf("menuentry");
            if (m >= 0) {
                int brace = cfg.indexOf('{', m), close = brace < 0 ? cfg.length() : cfg.indexOf('}', brace);
                if (close < 0) { close = cfg.length(); }
                int q1 = cfg.indexOf('"', m);
                if (q1 >= 0 && (brace < 0 || q1 < brace)) {
                    int q2 = cfg.indexOf('"', q1 + 1);
                    if (q2 > q1) { title = cfg.substring(q1 + 1, q2); }
                }
                String body = (brace >= 0 && close > brace) ? cfg.substring(brace + 1, close) : "";
                String[] lines = split(body, '\n');
                for (int i = 0; i < lines.length; i++) {
                    String line = lines[i].trim();
                    if (line.length() == 0 || line.startsWith("#")) { continue; }
                    int eq = line.indexOf('=');
                    if (eq > 0) {
                        String key = line.substring(0, eq).trim(), val = replace(line.substring(eq + 1).trim(), "\"", "");
                        if (key.equals("root")) { root = val; }
                        else if (key.equals("init")) { init = val; }
                    }
                }
            }
        }
        if (title == null || title.length() == 0) { title = "OpenTTY"; }
        if (root == null || root.length() == 0) { root = "/"; }
        if (init == null || init.length() == 0) { init = "/bin/init"; }
        Hashtable entry = new Hashtable();
        entry.put("title", title);
        entry.put("root", root);
        entry.put("init", init);
        return entry;
    }
    
    public void Boot() {
        if (Setup()) { return; }

        String cfg = read("/boot/grub.cfg", globals);

        if (cfg.equals("")) { Boot("/", "/bin/init"); } 
        else {
            int count = countbootEntries(cfg);
            if (count == 1) { Hashtable entry = parseBootEntry(cfg); cfg = null; BootEntry(entry); }
            else if (count > 1) { 
                bootEntries = new Vector();
                if (cfg.length() == 0) { }

                String[] lines = split(cfg, '\n');
                Hashtable cur = null;
                for (int i = 0; i < lines.length; i++) {
                    String line = lines[i].trim();
                    if (line.length() == 0 || line.startsWith("#")) { continue; }

                    if (line.startsWith("set ")) { continue; }
                    else if (line.startsWith("menuentry")) {
                        int q1 = line.indexOf('"'), q2 = q1 >= 0 ? line.indexOf('"', q1 + 1) : -1;
                        Hashtable entry = new Hashtable();
                        entry.put("title", q1 >= 0 && q2 > q1 ? line.substring(q1 + 1, q2) : "OpenTTY");
                        entry.put("root", "/");
                        entry.put("init", "/bin/init");
                        cur = entry;
                        bootEntries.addElement(cur);
                    }
                    else if (cur != null) {
                        if (line.equals("}")) { cur = null; continue; }
                        int eq = line.indexOf('=');
                        if (eq > 0) {
                            String key = line.substring(0, eq).trim(), val = replace(line.substring(eq + 1).trim(), "\"", "");
                            if (key.equals("root")) { cur.put("root", val); }
                            else if (key.equals("init")) { cur.put("init", val.length() == 0 ? "/bin/init" : val); }
                        }
                    }
                }
                cfg = null; 

                List menu = new List("Boot Menu", List.IMPLICIT);
                menu.addCommand(new Command("Boot", Command.OK, 1));
                menu.addCommand(new Command("Manual Boot", Command.ITEM, 2));
                menu.addCommand(new Command("Exit", Command.EXIT, 3));
                menu.setSelectCommand(List.SELECT_COMMAND);
                menu.setCommandListener(this);

                cfg = read("/boot/grub.cfg", globals);

                for (int i = 0; i < bootEntries.size(); i++) {
                    Hashtable e = (Hashtable) bootEntries.elementAt(i);
                    Object title = e.get("title");
                    menu.append(title != null ? (String) title : ("Entry " + i), null);
                }

                display.setCurrent(menu);
            }
            else { cfg = null; BootEntry(null); }
        }
    }
    public void Boot(String root, String init) {
        try {
            loadPasswd();
            loadPerms();
            restoreVfsMounts();
            restoreHomeDirs();
            String[] parts = splitArgs(init != null ? init : "");
            String program = parts.length > 0 ? parts[0] : init;
            Hashtable args = new Hashtable(); args.put(new Double(0), program);
            for (int i = 1; i < parts.length; i++) { args.put(new Double(i), parts[i]); }
            String r = (root == null || root.length() == 0) ? "/" : root;
            chroot = r.equals("/") ? "" : r;
            globals.put("ENV", new Hashtable()); globals.put("PWD", "/home/"); globals.put("USER", "root"); globals.put("ROOT", r); globals.put("ALIAS", new Hashtable());

            Process proc = new Process(this, "init", program, "root", 0, "1", new StringBuffer(), globals);

            sys.put("1", proc); proc.lua.globals.put("arg", args); proc.handler = proc.lua.getKernel();
            proc.lua.currentSource = program;
            String code = read(program, globals);
            if (code == null || code.length() == 0) {
                Form screen = new Form("Boot Error");
                screen.append("init not found: " + program);
                screen.addCommand(new Command("Exit", Command.OK, 1));
                screen.setCommandListener(this);
                display.setCurrent(screen);
                return;
            }
            BootClean();
            proc.lua.tokens = proc.lua.tokenize(code);

            while (proc.lua.peek().type != 0) { Object res = proc.lua.statement(globals); if (proc.lua.doreturn) { break; } }
        }
        catch (IllegalStateException e) { }
        catch (OutOfMemoryError e) {
            Form screen = new Form("SandBox");
            screen.append("Insufficient Memory");
            screen.append("Used Memory: " + ((runtime.totalMemory() / 1024) - (runtime.freeMemory())) + " KB\nFree Memory: " + (runtime.freeMemory() / 1024) + " KB\nTotal Memory: " + (runtime.totalMemory() / 1024) + "KB total");

            screen.addCommand(new Command("Exit", Command.OK, 1));
            screen.setCommandListener(this);
            display.setCurrent(screen);
        }
        catch (Throwable e) {
            Form screen = new Form(e instanceof Exception ? "SandBox" : "Kernel Panic");
            screen.append("An error occurred while OpenTTY tried to start!\n\nError: " + getCatch(e));
            screen.append(e instanceof Exception ? "If you tried to install a program in /bin/init it can be the error" : "Try to clear your data or update OpenTTY");

            screen.addCommand(new Command("Exit", Command.OK, 1));
            screen.setCommandListener(this);
            display.setCurrent(screen);
        }
    }

    public void BootEntry(Object entry) {
        Hashtable e = entry instanceof Hashtable ? (Hashtable) entry : null;
        String root = e != null && e.get("root") != null ? (String) e.get("root") : "/", init = e != null && e.get("init") != null ? (String) e.get("init") : "/bin/init";
        if (root == null || root.length() == 0) { root = "/"; }
        if (init == null || init.length() == 0) { init = "/bin/init"; }
        e = null;
        entry = null;
        Boot(root, init);
    }
    public void BootClean() { if (bootEntries != null) { bootEntries.removeAllElements(); } bootEntries = null; System.gc(); }
    // |
    // Graphics
    public Display display = Display.getDisplay(this);
    public Displayable previous = null;
    // |
    public void commandAction(Command c, Displayable d) {
        String screen = d.getTitle(), button = c.getLabel();

        if (button.equals("Exit")) { destroyApp(true); }
        else if (screen.equals("Boot Menu")) {
            if (c == List.SELECT_COMMAND || button.equals("Boot")) {
                int sel = ((List) d).getSelectedIndex();
                if (sel >= 0 && sel < bootEntries.size()) { BootEntry(bootEntries.elementAt(sel)); }
            }
            else if (button.equals("Manual Boot")) {
                Form boot = new Form("Manual Boot");
                boot.append(new TextField("Root", "/", 256, TextField.ANY));
                boot.append(new TextField("Init", "/bin/init", 256, TextField.ANY));
                boot.addCommand(new Command("Back", Command.BACK, 1));
                boot.addCommand(new Command("Boot", Command.OK, 2));
                boot.setCommandListener(this);
                previous = display.getCurrent();
                display.setCurrent(boot);
            }
        }
        else if (screen.equals("Manual Boot")) {
            if (button.equals("Back")) { display.setCurrent(previous); }
            else if (button.equals("Boot")) {
                String root = ((TextField) ((Form) d).get(0)).getString().trim(), init = ((TextField) ((Form) d).get(1)).getString().trim();
                if (root.equals("") || init.equals("")) { warn("Manual Boot", "Missing data!"); }
                else {
                    Hashtable entry = new Hashtable();
                    entry.put("root", root); entry.put("init", init);
                    BootEntry(entry);
                }
            }
        }
        else if (screen.equals("Config. OpenTTY")) {
            String bootcfg = "set default=0\n\nmenuentry \"OpenTTY\" {\n    root=/\n    init=/bin/init\n}";

            if (button.equals("New")) {
                Form entry = new Form("Boot Entry");
                entry.append(env(":: Create a boot entry for OpenTTY"));
                entry.append(new TextField("Title", "OpenTTY", 256, TextField.ANY));
                entry.append(new TextField("Root", "/", 256, TextField.ANY));
                entry.append(new TextField("Init", "/bin/init", 256, TextField.ANY));
                entry.addCommand(new Command("Add", Command.OK, 1));
                entry.addCommand(new Command("Back", Command.SCREEN, 2));
                entry.addCommand(new Command("Exit", Command.SCREEN, 3));
                entry.setCommandListener(this);
                display.setCurrent(entry);
                return;
            }
            else if (button.equals("Remove")) {
                int sel = ((List) d).getSelectedIndex();
                if (sel >= 0 && sel < bootEntries.size()) {
                    bootEntries.removeElementAt(sel);
                    ((List) d).delete(sel);
                    if (bootEntries.size() > 0) { ((List) d).setSelectedIndex(0, true); }
                    String cfg = "set default=0";
                    for (int i = 0; i < bootEntries.size(); i++) {
                        Hashtable e = (Hashtable) bootEntries.elementAt(i);
                        cfg += "\n\nmenuentry \"" + (String) e.get("title") + "\" {\n    root=" + (String) e.get("root") + "\n    init=" + (String) e.get("init") + "\n}";
                    }
                    write("/boot/grub.cfg", (bootEntries.size() == 0 ? "" : cfg).getBytes(), 0, globals);
                }
                return;
            }

            if (bootEntries.size() == 0) { warn("Config. OpenTTY", "Add a boot entry first!"); return; }
            else { write("/boot/grub.cfg", bootcfg.getBytes(), 0, globals); }

            if (button.equals("Finish")) { SetupFinished(); }
            else if (username.equals("") || passwd().equals("")) { SetupCredentials(true, isEmpty("/etc/hostname") || isEmpty("/etc/mirror")); }
            else if (isEmpty("/etc/hostname")) { DeviceName(true, isEmpty("/etc/mirror")); }
            else if (isEmpty("/etc/mirror")) { SetupMirror(true); }
        }
        else if (screen.equals("Boot Entry")) {
            if (button.equals("Back")) { display.setCurrent((List) graphics.get("boot")); }
            else {
                Form form = (Form) d;
                String title = ((TextField) form.get(1)).getString().trim();
                String root = ((TextField) form.get(2)).getString().trim();
                String init = ((TextField) form.get(3)).getString().trim();
                if (title.equals("") || root.equals("") || init.equals("")) { warn("Boot Entry", "Missing data!"); }
                else {
                    Hashtable entry = new Hashtable();
                    entry.put("title", title); entry.put("root", root); entry.put("init", init);
                    bootEntries.addElement(entry);

                    String cfg = "set default=0";
                    for (int i = 0; i < bootEntries.size(); i++) {
                        Hashtable e = (Hashtable) bootEntries.elementAt(i);
                        cfg += "\n\nmenuentry \"" + (String) e.get("title") + "\" {\n    root=" + (String) e.get("root") + "\n    init=" + (String) e.get("init") + "\n}";
                    }
                    write("/boot/grub.cfg", cfg.getBytes(), 0, globals);

                    List menu = (List) graphics.get("boot");
                    if (menu != null) {
                        menu.append(title, null);
                        menu.setSelectedIndex(menu.size() - 1, true);
                        display.setCurrent(menu);
                    }
                    ((TextField) form.get(1)).setString("");
                }
            }
        }
        else if (screen.equals("Credentials")) {
            if (button.equals("Back")) { display.setCurrent((List) graphics.get("boot")); }

            int size = ((Form) d).size();
            if (size == 2) {
                TextField quest = (TextField) ((Form) d).get(1);
                String value = quest.getString().trim();

                if (value.equals("")) { warn("Register", "Missing credentials!"); return; }
                else if (quest.getLabel().equals("Username")) {
                    if (value.equals("root")) { warn("Register", "Invalid username!"); quest.setString(""); return; }
                    else { writeRMS("OpenRMS", value.getBytes(), 1); }
                } 
                else { writeRMS("OpenRMS", String.valueOf(value.hashCode()).getBytes(), 2); }
            } else {
                TextField quest1 = (TextField) ((Form) d).get(1), quest2 = (TextField) ((Form) d).get(2);
                String user = quest1.getString().trim(), password = quest2.getString().trim();

                if (user.equals("") || password.equals("")) { warn("Register", "Missing credentials!"); return; }
                else if (user.equals("root")) { warn("Register", "Invalid username!"); quest1.setString(""); return; }
                else {
                    writeRMS("OpenRMS", user.getBytes(), 1);
                    writeRMS("OpenRMS", String.valueOf(password.hashCode()).getBytes(), 2);
                }
            }

            if (isEmpty("/etc/hostname") || graphics.get("hostname") != null) { DeviceName(true, isEmpty("/etc/mirror")); }
            else if (isEmpty("/etc/mirror")) { SetupMirror(true); }
            else { SetupFinished(); }
        }
        else if (screen.equals("Device Name")) {
            if (button.equals("Back")) {
                if (graphics.get("credentials") != null) { display.setCurrent((Form) graphics.get("credentials")); }
                else if (graphics.get("boot") != null) { display.setCurrent((List) graphics.get("boot")); }
            }
            else {
                String value = ((TextBox) d).getString().trim();
                if (value.equals("")) { warn("Setup", "A device name is required."); }
                else {
                    write("/etc/hostname", value, 0, globals);

                    if (isEmpty("/etc/mirror")) { SetupMirror(true); }
                    else { SetupFinished(); }
                }
            }
        }
        else if (screen.equals("Set mirrors")) {
            if (c == List.SELECT_COMMAND || button.equals("Select")) {
                int sel = ((List) d).getSelectedIndex();

                write("/etc/mirror", (sel == 0 ? "http://opentty.fun" : "https://raw.githubusercontent.com/mrlima4095/OpenTTY-J2ME/refs/heads/main").getBytes(), 0, globals);
                SetupFinished();
            }
            else if (graphics.get("hostname") != null) { display.setCurrent((TextBox) graphics.get("hostname")); }
            else if (graphics.get("credentials") != null) { display.setCurrent((Form) graphics.get("credentials")); }
            else { display.setCurrent((List) graphics.get("boot")); }
        }
        else if (screen.equals("Running")) {
            if (button.equals("Back")) { 
                if (taskMngrPIDs.size() == 0) { destroyApp(true); }
                else { display.setCurrent(previous); }
            } else if (button.equals("Interrupt")) {
                int sel = taskMngr.getSelectedIndex();
                if (sel >= 0 && sel < taskMngrPIDs.size()) {
                    String pid = (String) taskMngrPIDs.elementAt(sel);
                    int status = sendSignal(pid, "15", taskMngrUID);

                    if (status == 13) { notice("Interrupt", "Operation not permitted"); }
                    else if (status == 127) { notice("Interrupt", "No such process"); }
                    else { showTaskManager(taskMngrUID); }
                }
            } else if (c == List.SELECT_COMMAND) {
                int sel = taskMngr.getSelectedIndex();
                if (sel >= 0 && sel < taskMngrPIDs.size()) {
                    String pid = (String) taskMngrPIDs.elementAt(sel);
                    Process p = (Process) sys.get(pid);

                    if (p != null && p.screen != null) {
                        if (p.uid == taskMngrUID || taskMngrUID == 0) { display.setCurrent(p.screen); }
                        else { notice("Switch", "Operation not permitted"); }
                    }
                }
            }
        }
    }

    public int warn(String title, String message) { if (message == null || message.length() == 0) { return 2; } Alert alert = new Alert(title, message, null, AlertType.WARNING); alert.setTimeout(Alert.FOREVER); display.setCurrent(alert); return 0; }

    public int notice(String title, String message) { return notice(title, message, taskMngr); }
    public int notice(String title, String message, Displayable next) { if (message == null || message.length() == 0) { return 2; } Alert alert = new Alert(title, message, null, AlertType.WARNING); alert.setTimeout(2000); display.setCurrent(alert, next); return 0; }

    // Kernel
    // | 
    public String genpid() { do { lastPID++; } while (lastPID < 1 || sys.containsKey(String.valueOf(lastPID))); return String.valueOf(lastPID); }
    public String getpid(String name) {for (Enumeration KEYS = sys.keys(); KEYS.hasMoreElements();) { String PID = (String) KEYS.nextElement(); Process process = (Process) sys.get(PID); if (process != null && process.name != null && name != null && name.equals(process.name)) { return PID; } } return null; } 

    public int sendSignal(String pid, String signal, int uid) {
        if (pid == null) { return 2; }

        Process proc = (Process) sys.get(pid);
        if (proc == null) { return 127; }
        if (proc.uid != uid && uid != 0) { return 13; }

        if (!signal.equals("9") && proc.sighandler != null) {
            try {
                Vector args = new Vector();
                args.addElement(signal);
                ((Lua.LuaFunction) proc.sighandler).call(args);
            } catch (Throwable e) {

            }
        }

        if (proc.elf != null) { proc.elf.kill(); }
        else if (sys.containsKey(pid)) { sys.remove(pid); }

        if (signal.equals("9") && pid.equals("1")) { destroyApp(true); }
        return 0;
    }

    public int getCallerUid(Hashtable scope) {
        try {
            if (scope != null && scope.containsKey("_UID")) { return Integer.parseInt(String.valueOf(scope.get("_UID"))); }
            if (scope != null && scope.containsKey("USER")) { int u = getUserID((String) scope.get("USER")); if (u != -1) { return u; } }
        } catch (Exception e) { }
        return 1000;
    }
    public int getUserID(String user) {
        if (user == null) { return -1; }
        if (user.equals("root")) { return 0; }
        String[] e = (String[]) passwdEntries.get(user);
        if (e != null) { try { return Integer.parseInt(e[1]); } catch (Exception ex) { } }
        if (username != null && user.equals(username)) { return 1000; }
        return -1;
    }
    public boolean isRootCaller(Hashtable scope) { return getCallerUid(scope) == 0; }
    public String getUser(int uid) {
        if (uid == 0) { return "root"; }
        for (Enumeration keys = passwdEntries.keys(); keys.hasMoreElements();) {
            String name = (String) keys.nextElement();
            String[] e = (String[]) passwdEntries.get(name);
            if (e != null && e[1].equals(String.valueOf(uid))) { return name; }
        }
        if (uid == 1000 && username != null) { return username; }
        return null;
    }

    // | /etc/passwd rows: { hash, uid, gid, GECOS, home, shell }
    // | The only persistent user table. OpenRMS record 2 remains the root
    // | password authority; the primary user gets a copy on first boot and can
    // | change their own password independently afterwards.
    public String[] passwdEntry(String user) {
        return user == null ? null : (String[]) passwdEntries.get(user);
    }
    public String userHash(String user) {
        if (user == null) { return null; }
        if (user.equals("root")) { return passwd(); }
        String[] e = (String[]) passwdEntries.get(user);
        return e == null ? null : e[0];
    }
    public boolean checkUserPass(String user, String query) {
        String hash = userHash(user);
        return query != null && hash != null && hash.length() > 0 && String.valueOf(query.hashCode()).equals(hash);
    }
    public String userHome(String user) {
        if (user == null || user.equals("root")) { return "/root/"; }
        String[] e = (String[]) passwdEntries.get(user);
        String home = e == null || e.length < 5 || e[4] == null || e[4].length() == 0 ? "/home/" + user : e[4];
        return home.endsWith("/") ? home : home + "/";
    }
    public String primaryHome() {
        return username != null && username.length() > 0 && !username.equals("root") ? "/home/" + username + "/" : null;
    }
    public int addUser(String name, String hash) { return addUser(name, hash, null, null); }
    // | Create a user with an optional custom home directory and login shell.
    // | Defaults: /home/<user> and /bin/xterm (the MIDlet terminal).
    public int addUser(String name, String hash, String home, String shell) {
        if (name == null || name.length() == 0 || name.equals("root") || name.equals(username)
            || name.indexOf(':') >= 0 || name.indexOf('/') >= 0) { return 2; }
        if (passwdEntries.containsKey(name)) { return 128; }
        String dir = home == null || home.trim().length() == 0 ? "/home/" + name : normPermPath(home.trim());
        String sh = shell == null || shell.trim().length() == 0 ? "/bin/xterm" : shell.trim();
        if (!dir.startsWith("/") || dir.indexOf("..") >= 0 || !sh.startsWith("/") || sh.indexOf(':') >= 0) { return 2; }
        String uid = String.valueOf(lastID);
        passwdEntries.put(name, new String[] { hash == null ? "" : hash, uid, uid, "", dir, sh });
        lastID++;
        return savePasswd();
    }
    public int delUser(String name) {
        if (name == null || name.length() == 0 || name.equals("root") || name.equals(username)) { return 13; }
        if (!passwdEntries.containsKey(name)) { return 127; }
        passwdEntries.remove(name);
        return savePasswd();
    }
    public int setUserPass(String name, String hash) {
        if (name == null || name.length() == 0) { return 2; }
        String[] e = (String[]) passwdEntries.get(name);
        if (e == null) { return 127; }
        e[0] = hash == null ? "" : hash;
        return savePasswd();
    }
    public void loadPasswd() {
        passwdEntries = new Hashtable();
        byte[] raw = readVfsFile("/etc/passwd");
        String content = raw == null ? "" : new String(raw);
        String[] lines = split(content, '\n');
        int max = 1000;
        for (int i = 0; i < lines.length; i++) {
            String line = lines[i].trim();
            if (line.length() == 0 || line.startsWith("#")) { continue; }
            String[] cols = split(line, ':');
            if (cols.length < 7) { continue; }
            try {
                String name = cols[0].trim();
                int uid = Integer.parseInt(cols[2].trim());
                int gid = Integer.parseInt(cols[3].trim());
                if (name.length() == 0 || name.equals("root") || uid < 0 || gid < 0) { continue; }
                String home = normPermPath(cols[5].trim());
                String shell = cols[6].trim();
                if (!home.startsWith("/") || home.indexOf("..") >= 0 || !shell.startsWith("/")) { continue; }
                String[] entry = new String[] { cols[1].trim(), String.valueOf(uid), String.valueOf(gid), cols[4], home, shell };
                passwdEntries.put(name, entry);
                if (uid > max) { max = uid; }
            } catch (Exception e) { }
        }
        lastID = max + 1;
        boolean changed = false;
        if (username != null && username.length() > 0 && !username.equals("root") && !passwdEntries.containsKey(username)) {
            passwdEntries.put(username, new String[] { passwd(), "1000", "1000", "", "/home/" + username, "/bin/xterm" });
            changed = true;
        }
        if (changed || raw == null) { savePasswd(); }
    }
    public int savePasswd() {
        StringBuffer out = new StringBuffer();
        out.append("root:").append(passwd()).append(":0:0::/root:/bin/xterm\n");
        for (Enumeration keys = passwdEntries.keys(); keys.hasMoreElements();) {
            String name = (String) keys.nextElement();
            String[] e = (String[]) passwdEntries.get(name);
            if (e == null) { continue; }
            out.append(name).append(':').append(e[0]).append(':').append(e[1]).append(':').append(e[2])
               .append(':').append(e[3]).append(':').append(e[4]).append(':').append(e[5]).append('\n');
        }
        return writeVfsFile("/etc/passwd", out.toString().getBytes());
    }

    // | /etc/permissions rows: { owner_uid, gid, mode } with mode as octal text.
    // | Longest matching ancestor wins; root bypasses the mode bits.
    public String normPermPath(String path) {
        if (path == null) { return "/"; }
        while (path.length() > 1 && path.endsWith("/")) { path = path.substring(0, path.length() - 1); }
        return path.length() == 0 ? "/" : path;
    }
    public String formatMode(int mode) {
        String oct = Integer.toOctalString(mode & 07777);
        while (oct.length() < 4) { oct = "0" + oct; }
        return oct;
    }
    public int parseMode(String mode) {
        try { return Integer.parseInt(mode.trim(), 8) & 07777; } catch (Exception e) { return -1; }
    }
    public int parseUid(String value, int fallback) {
        try { return Integer.parseInt(value.trim()); } catch (Exception e) { return fallback; }
    }
    public boolean isPermDir(String path) {
        String key = normPermPath(path);
        if (key.equals("/") || key.equals("/bin") || key.equals("/etc") || key.equals("/lib") || key.equals("/boot")
            || key.equals("/home") || key.equals("/tmp") || key.equals("/mnt") || key.equals("/dev")
            || key.equals("/proc") || key.equals("/root") || key.equals("/var") || key.equals("/var/mail")) { return true; }
        return fs.containsKey(key + "/");
    }
    public String[] permFor(String path) { return permFor(path, isPermDir(path)); }
    public String[] permFor(String path, boolean dir) {
        String key = normPermPath(path);
        String[] exact = (String[]) permEntries.get(key);
        if (exact != null) { return exact; }
        // Mailboxes belong to their user by default so sendmail can deliver
        // without being able to read another user's mail.
        if (key.startsWith("/var/mail/")) {
            String user = key.substring(10);
            int slash = user.indexOf('/');
            if (slash >= 0) { user = user.substring(0, slash); }
            int uid = getUserID(user);
            if (uid >= 0) { return new String[] { String.valueOf(uid), String.valueOf(uid), "0600" }; }
        }
        int slash = key.lastIndexOf('/');
        while (slash > 0) {
            key = key.substring(0, slash);
            String[] found = (String[]) permEntries.get(key);
            if (found != null) {
                // Files inherit their directory's mode minus execute bits,
                // except in the system executable directories.
                int mode = parseMode(found[2]);
                if (!dir && !key.equals("/bin") && !key.equals("/lib") && !key.equals("/boot")) {
                    return new String[] { found[0], found[1], formatMode(mode & 0666) };
                }
                return found;
            }
            slash = key.lastIndexOf('/');
        }
        return new String[] { "0", "0", "0755" };
    }
    public boolean canBit(String path, int uid, int bit) { return canBit(path, uid, bit, isPermDir(path)); }
    public boolean canBit(String path, int uid, int bit, boolean dir) {
        if (uid == 0) { return true; }
        String[] p = permFor(path, dir);
        int mode = parseMode(p[2]);
        int owner = parseUid(p[0], 0), gid = parseUid(p[1], 0);
        int bits = uid == owner ? ((mode >> 6) & 7) : (gid == uid ? ((mode >> 3) & 7) : (mode & 7));
        return (bits & bit) == bit;
    }
    public boolean canTraverse(String path, int uid) {
        if (uid == 0) { return true; }
        String key = normPermPath(path);
        int slash = key.lastIndexOf('/');
        while (slash > 0) {
            key = key.substring(0, slash);
            if (!canBit(key, uid, 1, true)) { return false; }
            slash = key.lastIndexOf('/');
        }
        return true;
    }
    public boolean canRead(String path, int uid) { return canTraverse(path, uid) && canBit(path, uid, 4); }
    public boolean canExecute(String path, int uid) { return !isPermDir(path) && canTraverse(path, uid) && canBit(path, uid, 1); }
    public boolean canWrite(String path, int uid) {
        if (uid == 0) { return true; }
        String key = normPermPath(path);
        int slash = key.lastIndexOf('/');
        String parent = slash <= 0 ? "/" : key.substring(0, slash);
        if (!canTraverse(parent, uid) || !canBit(parent, uid, 2, true)) { return false; }
        if (permEntries.containsKey(key) && !canBit(key, uid, 2)) { return false; }
        return true;
    }
    public boolean canDelete(String path, int uid) {
        if (!canWrite(path, uid)) { return false; }
        if (uid == 0) { return true; }
        String key = normPermPath(path);
        int slash = key.lastIndexOf('/');
        String parent = slash <= 0 ? "/" : key.substring(0, slash);
        String[] pp = permFor(parent, true);
        if ((parseMode(pp[2]) & 01000) != 0) {
            int fileOwner = parseUid(permFor(key)[0], 0), dirOwner = parseUid(pp[0], 0);
            if (uid != fileOwner && uid != dirOwner) { return false; }
        }
        return true;
    }
    public int chmod(String path, String mode, int uid) {
        String key = normPermPath(path);
        int m = parseMode(mode);
        if (m < 0) { return 22; }
        String[] own = (String[]) permEntries.get(key);
        if (own == null) { own = permFor(key); }
        if (uid != 0 && uid != parseUid(own[0], 0)) { return 13; }
        permEntries.put(key, new String[] { own[0], own[1], formatMode(m) });
        return savePerms();
    }
    public int chown(String path, String spec, int uid) {
        if (uid != 0) { return 13; }
        String key = normPermPath(path);
        String[] own = (String[]) permEntries.get(key);
        if (own == null) { own = permFor(key); }
        int owner = parseUid(own[0], 0), gid = parseUid(own[1], 0);
        int colon = spec.indexOf(':');
        String userPart = colon >= 0 ? spec.substring(0, colon) : spec;
        String groupPart = colon >= 0 ? spec.substring(colon + 1) : null;
        if (userPart.length() > 0) {
            int u = getUserID(userPart);
            if (u < 0) {
                try { u = Integer.parseInt(userPart); } catch (Exception e) { return 127; }
            }
            owner = u;
            if (groupPart == null) { gid = u; }
        }
        if (groupPart != null && groupPart.length() > 0) {
            int g = getUserID(groupPart);
            if (g < 0) {
                try { g = Integer.parseInt(groupPart); } catch (Exception e) { return 127; }
            }
            gid = g;
        }
        permEntries.put(key, new String[] { String.valueOf(owner), String.valueOf(gid), formatMode(parseMode(own[2])) });
        return savePerms();
    }
    public void removePermRows(String prefix) {
        Vector dead = new Vector();
        for (Enumeration e = permEntries.keys(); e.hasMoreElements();) {
            String key = (String) e.nextElement();
            if (key.equals(prefix) || key.startsWith(prefix + "/")) { dead.addElement(key); }
        }
        for (int i = 0; i < dead.size(); i++) { permEntries.remove(dead.elementAt(i)); }
        if (!dead.isEmpty()) { savePerms(); }
    }
    public void syncPermUsers() {
        boolean changed = false;
        for (Enumeration keys = passwdEntries.keys(); keys.hasMoreElements();) {
            String name = (String) keys.nextElement();
            String[] e = (String[]) passwdEntries.get(name);
            if (e == null || e.length < 5) { continue; }
            String home = normPermPath(e[4]);
            if (home.startsWith("/") && home.length() > 1 && !permEntries.containsKey(home)) {
                permEntries.put(home, new String[] { e[1], e[2], "0700" });
                changed = true;
            }
        }
        if (changed) { savePerms(); }
    }
    public void loadPerms() {
        permEntries = new Hashtable();
        byte[] raw = readVfsFile("/etc/permissions");
        String content = raw == null ? "" : new String(raw);
        String[] lines = split(content, '\n');
        int count = 0;
        for (int i = 0; i < lines.length; i++) {
            String line = lines[i].trim();
            if (line.length() == 0 || line.startsWith("#")) { continue; }
            String[] cols = split(line, ' ');
            Vector parts = new Vector();
            for (int j = 0; j < cols.length; j++) { if (cols[j].length() > 0) { parts.addElement(cols[j]); } }
            if (parts.size() < 4) { continue; }
            int mode = parseMode((String) parts.elementAt(3));
            if (mode < 0) { continue; }
            permEntries.put(normPermPath((String) parts.elementAt(0)),
                new String[] { (String) parts.elementAt(1), (String) parts.elementAt(2), formatMode(mode) });
            count++;
        }
        if (count == 0) {
            permEntries.put("/", new String[] { "0", "0", "0755" });
            permEntries.put("/bin", new String[] { "0", "0", "0755" });
            permEntries.put("/etc", new String[] { "0", "0", "0755" });
            permEntries.put("/etc/passwd", new String[] { "0", "0", "0644" });
            permEntries.put("/etc/permissions", new String[] { "0", "0", "0644" });
            permEntries.put("/lib", new String[] { "0", "0", "0755" });
            permEntries.put("/boot", new String[] { "0", "0", "0755" });
            permEntries.put("/root", new String[] { "0", "0", "0700" });
            permEntries.put("/home", new String[] { "0", "0", "0755" });
            permEntries.put("/dev", new String[] { "0", "0", "0777" });
            permEntries.put("/mnt", new String[] { "0", "0", "0777" });
            permEntries.put("/tmp", new String[] { "0", "0", "1777" });
            permEntries.put("/var/mail", new String[] { "0", "0", "1777" });
            savePerms();
        }
        syncPermUsers();
    }
    public int savePerms() {
        String[] keys = new String[permEntries.size()];
        int n = 0;
        for (Enumeration e = permEntries.keys(); e.hasMoreElements();) { keys[n++] = (String) e.nextElement(); }
        for (int i = 1; i < n; i++) {
            String k = keys[i]; int j = i - 1;
            while (j >= 0 && keys[j].compareTo(k) > 0) { keys[j + 1] = keys[j]; j--; }
            keys[j + 1] = k;
        }
        StringBuffer out = new StringBuffer("# path owner gid mode (octal)\n");
        for (int i = 0; i < n; i++) {
            String[] p = (String[]) permEntries.get(keys[i]);
            out.append(keys[i]).append(' ').append(p[0]).append(' ').append(p[1]).append(' ').append(p[2]).append('\n');
        }
        return writeVfsFile("/etc/permissions", out.toString().getBytes());
    }
    public static Hashtable scopeEnv(Hashtable scope) {
        Object env = scope == null ? null : scope.get("ENV");
        return env instanceof Hashtable ? (Hashtable) env : null;
    }
    public static Hashtable ensureScopeEnv(Hashtable scope) {
        if (scope == null) { return new Hashtable(); }
        Object env = scope.get("ENV");
        if (!(env instanceof Hashtable)) { env = new Hashtable(); scope.put("ENV", env); }
        return (Hashtable) env;
    }
    public static Hashtable cloneScope(Hashtable src) {
        Hashtable dst = new Hashtable();
        for (Enumeration e = src.keys(); e.hasMoreElements();) {
            Object k = e.nextElement();
            Object v = src.get(k);
            if (k.equals("ENV") && v instanceof Hashtable) {
                Hashtable env = new Hashtable(), srcEnv = (Hashtable) v;
                for (Enumeration ek = srcEnv.keys(); ek.hasMoreElements();) { Object key = ek.nextElement(); env.put(key, srcEnv.get(key)); }
                dst.put(k, env);
            } else { dst.put(k, v); }
        }
        if (!dst.containsKey("ENV")) { dst.put("ENV", new Hashtable()); }
        return dst;
    }

    public List taskMngr = null;
    private Vector taskMngrPIDs = null;
    private int taskMngrUID = 1000;
    public void showTaskManager(int uid) {
        taskMngrUID = uid;
        if (taskMngr == null) {
            taskMngr = new List("Running", List.IMPLICIT);
            taskMngr.addCommand(new Command("Back", Command.BACK, 1));
            taskMngr.addCommand(new Command("Interrupt", Command.STOP, 2));
            taskMngr.setSelectCommand(List.SELECT_COMMAND);
            taskMngr.setCommandListener(this);
        } else {
            taskMngr.deleteAll();
        }

        Displayable current = display.getCurrent();
        if (current != taskMngr) { previous = display.getCurrent(); }
        
        taskMngrPIDs = new Vector();
        for (Enumeration keys = sys.keys(); keys.hasMoreElements();) {
            String pid = (String) keys.nextElement();
            Process p = (Process) sys.get(pid);
            if (p != null && p.screen != null) {
                taskMngr.append((p.screen.getTitle()) + " [" + pid + "]", null);
                taskMngrPIDs.addElement(pid);
            }
        }

        display.setCurrent(taskMngr);
    }
    // | 
    public OpenTTY getInstance() { return this; }
    public String getThreadName(Thread thr) { String name = thr.getName(); String[] generic = { "Thread-0", "Thread-1", "MIDletEventQueue", "main" }; for (int i = 0; i < generic.length; i++) { if (name.equals(generic[i])) { name = "MIDlet"; break; } } return name; }
    // Java
    public int javaClass(String name) { try { Class.forName(name); return 0; } catch (ClassNotFoundException e) { return 3; } } 
    public String getName() { String s; StringBuffer BUFFER = new StringBuffer(); if ((s = System.getProperty("java.vm.name")) != null) { BUFFER.append(s).append(", ").append(System.getProperty("java.vm.vendor")); if ((s = System.getProperty("java.vm.version")) != null) { BUFFER.append('\n').append(s); } if ((s = System.getProperty("java.vm.specification.name")) != null) { BUFFER.append('\n').append(s); } } else if ((s = System.getProperty("com.ibm.oti.configuration")) != null) { BUFFER.append("J9 VM, IBM (").append(s).append(')'); if ((s = System.getProperty("java.fullversion")) != null) { BUFFER.append("\n\n").append(s); } } else if ((s = System.getProperty("com.oracle.jwc.version")) != null) { BUFFER.append("OJWC v").append(s).append(", Oracle"); } else if (javaClass("com.sun.cldchi.jvm.JVM") == 0) { BUFFER.append("CLDC Hotspot Implementation, Sun"); } else if (javaClass("com.sun.midp.Main") == 0) { BUFFER.append("KVM, Sun (MIDP)"); } else if (javaClass("com.sun.cldc.io.ConsoleOutputStream") == 0) { BUFFER.append("KVM, Sun (CLDC)"); } else if (javaClass("com.jblend.util.SortedVector") == 0) { BUFFER.append("JBlend, Aplix"); } else if (javaClass("com.jbed.io.CharConvUTF8") == 0) { BUFFER.append("Jbed, Esmertec/Myriad Group"); } else if (javaClass("MahoTrans.IJavaObject") == 0) { BUFFER.append("MahoTrans"); } else { BUFFER.append("Unknown"); } return BUFFER.append('\n').toString(); }


    // String & Environment
    public String getCommand(String text) { int spaceIndex = text.indexOf(' '); if (spaceIndex == -1) { return text; } else { return text.substring(0, spaceIndex); } }
    public String getArgument(String text) { int spaceIndex = text.indexOf(' '); if (spaceIndex == -1) { return ""; } else { return text.substring(spaceIndex + 1).trim(); } }
    // Locate an executable by searching PATH (env var), so commands such as
    // `cp` resolve through /bin:/usr/bin instead of a hardcoded /bin/ prefix.
    // Commands containing '/' are used verbatim as a path.
    public String findProgram(String cmd, Hashtable scope) {
        if (cmd == null || cmd.length() == 0) { return null; }
        if (cmd.indexOf('/') >= 0) { return cmd; }
        String path = "/bin";
        Hashtable env = scopeEnv(scope);
        if (env != null && env.containsKey("PATH")) { path = String.valueOf(env.get("PATH")); }
        String[] dirs = split(path, ':');
        for (int i = 0; i < dirs.length; i++) {
            String dir = dirs[i].trim();
            if (dir.length() == 0) { dir = "/bin"; }
            String candidate = dir.endsWith("/") ? dir + cmd : dir + "/" + cmd;
            try { InputStream is = getInputStream(candidate, scope); if (is != null) { try { is.close(); } catch (Exception e) {} return candidate; } }
            catch (Exception e) { }
        }
        return null;
    }
    // |
    public String replace(String source, String target, String replacement) { if (target.length() == 0 || source.indexOf(target) < 0) { return source; } StringBuffer result = new StringBuffer(); int start = 0, end; while ((end = source.indexOf(target, start)) >= 0) { result.append(source.substring(start, end)); result.append(replacement); start = end + target.length(); } result.append(source.substring(start)); return result.toString(); }
    public String env(String text, Hashtable scope) {
        if (scope != null && scope.get("PWD") instanceof String) { text = replace(text, "$PATH", (String) scope.get("PWD")); }
        return escape(envVars(text, scope != null ? scope : globals));
    }
    public String env(String text) { return env(text, globals); }
    public String envVars(String text, Hashtable scope) {
        Hashtable env = scopeEnv(scope);
        if ((env == null || !env.containsKey("USER")) && (scope == null || !scope.containsKey("USER"))) { text = replace(text, "$USER", username); }
        if (env != null) {
            for (Enumeration keys = env.keys(); keys.hasMoreElements();) {
                Object keyObj = keys.nextElement();
                Object value = env.get(keyObj);
                if (keyObj instanceof String && value != null) { text = replace(text, "$" + keyObj, String.valueOf(value)); }
            }
        }
        if (scope != null) {
            for (Enumeration keys = scope.keys(); keys.hasMoreElements();) {
                Object keyObj = keys.nextElement();
                Object value = scope.get(keyObj);
                if (keyObj instanceof String && !keyObj.equals("ENV") && value instanceof String) { text = replace(text, "$" + keyObj, (String) value); }
            }
        }
        return replace(text, "$.", "$");
    }
    public String envVars(String text) { return envVars(text, globals); }
    public String escape(String text) { if (text.indexOf('\\') < 0 && text.indexOf('.') < 0) { return text; } text = replace(text, "\\n", "\n"); text = replace(text, "\\r", "\r"); text = replace(text, "\\t", "\t"); text = replace(text, "\\b", "\b"); text = replace(text, "\\\\", "\\"); text = replace(text, "\\.", "\\"); return text; }
    public String getCatch(Throwable e) { String message = e.getMessage(); return message == null || message.length() == 0 || message.equals("null") ? e.getClass().getName() : e.getClass().getName() + ": " + message; }
    // |
    public String getcontent(String file, Hashtable scope) { return file.startsWith("/") ? read(file, scope) : read(((String) scope.get("PWD")) + file, scope); }
    public String getpattern(String text) { return text.trim().startsWith("\"") && text.trim().endsWith("\"") ? text.substring(1, text.length() - 1) : text.trim(); } // replace(text, "\"", "")
    // | (Arrays)
    public String[] split(String content, char div) { Vector lines = new Vector(); int start = 0; for (int i = 0; i < content.length(); i++) { if (content.charAt(i) == div) { lines.addElement(content.substring(start, i)); start = i + 1; } } if (start < content.length()) { lines.addElement(content.substring(start)); } String[] result = new String[lines.size()]; lines.copyInto(result); return result; }
    public String[] splitArgs(String input) { Vector result = new Vector(); StringBuffer current = new StringBuffer(); boolean inDoubleQuotes = false, inSingleQuotes = false, escaped = false; for (int i = 0; i < input.length(); i++) { char c = input.charAt(i); if (escaped) { current.append(c); escaped = false; continue; } if (c == '\\') { if (inDoubleQuotes || inSingleQuotes) { escaped = true; } else { current.append(c); } continue; } if (c == '"' && !inSingleQuotes) { inDoubleQuotes = !inDoubleQuotes; current.append(c); continue; } if (c == '\'' && !inDoubleQuotes) { inSingleQuotes = !inSingleQuotes; current.append(c); continue; } if (c == ' ' && !inDoubleQuotes && !inSingleQuotes) { if (current.length() > 0) { result.addElement(current.toString()); current.setLength(0); } continue; } current.append(c); } if (current.length() > 0) { result.addElement(current.toString()); } String[] array = new String[result.size()]; for (int i = 0; i < result.size(); i++) { array[i] = getpattern((String) result.elementAt(i)); } return array; }
    

    // FileSystem
    // | Print
    public void print(String message, Object stdout) { print(message, stdout, 1000, globals, true); }
    public void print(String message, Object stdout, int id, Hashtable scope) { print(message, stdout, id, scope, true); }
    public void print(String message, Object stdout, int id, Hashtable scope, boolean newLine) {
        String separator = newLine ? "\n" : "";
        if (stdout == null) { }
        else if (stdout instanceof StringItem) { String current = ((StringItem) stdout).getText(), output = current == null || current.length() == 0 ? message : current + separator + message; ((StringItem) stdout).setText(output); }
        else if (stdout instanceof StringBuffer) { ((StringBuffer) stdout).append(separator).append(message); }
        else if (stdout instanceof String) { String current = read((String) stdout, scope); write((String) stdout, (current == null || current.length() == 0 ? "" : current + separator) + message, getCallerUid(scope), scope); }
        else if (stdout instanceof OutputStream) { try { ((OutputStream) stdout).write((message + separator).getBytes()); ((OutputStream) stdout).flush(); } catch (Exception e) { } }
    }
    // | RMS Basic
    public static String loadRMS(String filename, int index) { String result = ""; RecordStore RMS = null; try { RMS = RecordStore.openRecordStore(filename, true); if (RMS.getNumRecords() >= index) { byte[] data = RMS.getRecord(index); if (data != null) { result = new String(data); } } } catch (RecordStoreException e) { } try { if (RMS != null) { RMS.closeRecordStore(); } } catch (RecordStoreException e) { } return result; }
    public int writeRMS(String filename, byte[] data, int index) { try { RecordStore CONN = RecordStore.openRecordStore(filename, true); while (CONN.getNumRecords() < index) { CONN.addRecord("".getBytes(), 0, 0); } CONN.setRecord(index, data, 0, data.length); if (CONN != null) { CONN.closeRecordStore(); } } catch (Exception e) { return 1; } return 0; }
    // | Write
    public int write(String filename, String data, int id, Hashtable scope) { return write(filename, data.getBytes(), id, scope); }
    public int write(String filename, byte[] data, int id, Hashtable scope) {
        if ((filename = redirect(solvepath(filename, scope))) == null || filename.length() == 0) { return 2; }
        int caller = (scope != null && scope.containsKey("_UID")) ? getCallerUid(scope) : id;
        if (!canWrite(filename, caller)) { return 13; }
        if (filename.startsWith("/mnt/")) { FileConnection fs = null; OutputStream out = null; try { fs = (FileConnection) Connector.open("file:///" + filename.substring(5), Connector.READ_WRITE); if (!fs.exists()) { fs.create(); } out = fs.openOutputStream(); out.write(data); out.flush(); } catch (Exception e) { return (e instanceof SecurityException) ? 13 : 1; } finally { try { if (out != null) { out.close(); } } catch (Exception e) { } try { if (fs != null) { fs.close(); } } catch (Exception e) { } } } 
        else if (filename.startsWith("/home/")) {
            if (filename.endsWith("/")) { return 2; }
            String rms = homeRmsName(filename);
            if (rms != null) {
                if (homeStoreIsDirectory(rms)) { return 21; }
                return writeRMS(rms, data, 1);
            }
            String parent = filename.substring(0, filename.lastIndexOf('/'));
            if (!isHomeDirectory(parent)) { return 127; }
            return writeVfsFile(filename, data);
        } 
        else if (filename.startsWith("/") && vfsDirIndex(filename.substring(0, filename.lastIndexOf('/') + 1)) != -1) {
            String full = filename;
            int slash = filename.lastIndexOf('/');
            String dir = slash < 0 ? filename : filename.substring(0, slash + 1);
            String name = slash < 0 ? filename : filename.substring(slash + 1);
            int index = vfsDirIndex(dir);

            if (name.equals("") || index == -1) { return 2; }
            else {
                if (index >= 6) { registerVfsDir(dir); }
                int result = writeVfsFile(full, data);
                return result;
            }
        }
        else if (filename.startsWith("/dev/")) { if ((filename = filename.substring(5)).equals("")) { return 2; } else if (filename.equals("null")) { } else { return 5; } }
        else if (filename.startsWith("/tmp/")) { if ((filename = filename.substring(5)).equals("")) { return 2; } else { tmp.put(filename, data); } }
        else if (filename.startsWith("/")) { return 5; }
        
        return 0; 
    }
    public int deleteFile(String filename, int id, Hashtable scope) { 
        if ((filename = redirect(solvepath(filename, scope))) == null || filename.length() == 0) { return 2; }
        String target = normPermPath(filename);
        String home = primaryHome();
        if (home != null && target.equals(normPermPath(home))) { return 13; }
        if (!canDelete(target, id)) { return 13; }
        if (target.startsWith("/home/")) { 
            String rms = homeRmsName(target);
            if (rms != null) {
                if (rms.equals("OpenRMS") || rms.startsWith("OpenRMS-")) { return 13; }
                int status;
                try { RecordStore.deleteRecordStore(rms); status = 0; }
                catch (RecordStoreNotFoundException e) { status = 127; }
                catch (Exception e) { status = 1; }
                return status;
            }
            if (fs.containsKey(target + "/")) { return removeVirtualDir(target); }
            int vfsStatus = deleteVfsFile(target);
            return vfsStatus == 5 ? 127 : vfsStatus;
        }
        else if (target.startsWith("/mnt/")) { 
            try { 
                FileConnection CONN = (FileConnection) Connector.open("file:///" + target.substring(5), Connector.READ_WRITE); 
                if (CONN.exists()) { CONN.delete(); } 
                else { return 127; } 
                
                CONN.close(); 
            } 
            catch (Exception e) { return e instanceof SecurityException ? 13 : 1; } 
        }
        else if (target.startsWith("/") && target.length() > 1 && (target.lastIndexOf('/') <= 0 || vfsDirIndex(target.substring(0, target.lastIndexOf('/') + 1)) != -1)) {
            int slash = target.lastIndexOf('/');
            String dir = slash <= 0 ? "/" : target.substring(0, slash + 1);
            String name = target.substring(slash + 1);
            if (name.equals("")) { return 2; }

            String subdir = dir + name + "/";
            if (fs.containsKey(subdir)) {
                clearVfsDirectory(subdir);
                Vector mounts = new Vector();
                for (Enumeration e = fs.keys(); e.hasMoreElements();) { String k = (String) e.nextElement(); if (k.startsWith(subdir)) { mounts.addElement(k); } }
                for (int i = 0; i < mounts.size(); i++) { fs.remove((String) mounts.elementAt(i)); }
                unpersistVfsMount(subdir);
                Vector struct = (Vector) fs.get(dir);
                if (struct != null) { struct.removeElement(name + "/"); }
                return 0;
            }

            int index = vfsDirIndex(dir);
            if (index == -1) { return 5; }
            int result = deleteVfsFile(target);
            return result;
        }
        else if (target.startsWith("/tmp/")) {
            String rel = target.substring(5);
            if (rel.equals("")) { }
            else if (fs.containsKey("/tmp/" + rel + "/")) { return removeVirtualDir("/tmp/" + rel); }
            else if (tmp.containsKey(rel)) { tmp.remove(rel); }
            else { return 127; }
        }
        else if (target.startsWith("/")) { return 5; }
        
        return 0; 
    }
    // | Read
    public InputStream getInputStream(String filename, Hashtable scope) throws Exception {
        if ((filename = redirect(solvepath(filename, scope))) == null) { return null; }
        if (!canRead(filename, getCallerUid(scope))) { return null; }
        if (filename.startsWith("/home/")) {
            // The primary user's direct files are the legacy RMS record stores
            // remapped under /home/<principal>/ (no copying, old versions stay
            // compatible). Everything else lives in the paged VFS stores.
            String rms = homeRmsName(filename);
            if (rms != null) {
                if (homeStoreIsDirectory(rms)) { return null; }
                RecordStore rs = null;
                try {
                    rs = RecordStore.openRecordStore(rms, false);
                    if (rs.getNumRecords() > 0) { return new ByteArrayInputStream(rs.getRecord(1)); }
                } finally { if (rs != null) { rs.closeRecordStore(); } }
                return null;
            }
            byte[] page = readVfsFile(filename);
            return page == null ? null : new ByteArrayInputStream(page);
        } 
        else if (filename.startsWith("/mnt/")) { return ((FileConnection) Connector.open("file:///" + filename.substring(5), Connector.READ)).openInputStream(); } 
        else if (filename.startsWith("/tmp/")) { return tmp.containsKey(filename = filename.substring(5)) ? new ByteArrayInputStream((byte[]) tmp.get(filename)) : null; } 
        else {
            if (filename.startsWith("/dev/")) {
                filename = filename.substring(5);
                String content = filename.equals("random") ? String.valueOf(random.nextInt(256)) : filename.equals("stdin") ? "" : filename.equals("stdout") ? "" : filename.equals("null") ? "\r" : filename.equals("zero") ? "\0" : null;
                if (content != null) { return new ByteArrayInputStream(content.getBytes("UTF-8")); }

                filename = "/dev/" + filename;
            }
            else if (filename.startsWith("/proc/")) {
                String content = readProc(filename, getCallerUid(scope));
                if (content != null) { return new ByteArrayInputStream(content.getBytes("UTF-8")); }
                return null;
            }
            else if (filename.startsWith("/") && vfsDirIndex(filename.substring(0, filename.lastIndexOf('/') + 1)) != -1) {
                if (filename.startsWith("/root/") && !isRootCaller(scope)) { return null; }
                String full = filename;
                int slash = filename.lastIndexOf('/');
                String dir = slash < 0 ? filename : filename.substring(0, slash + 1);
                String name = slash < 0 ? filename : filename.substring(slash + 1);
                if (vfsDirIndex(dir) != -1) {
                    byte[] content = readVfsFile(full);
                    if (content != null) { return new ByteArrayInputStream(content); }
                }
                filename = full;
            }

            InputStream is = getClass().getResourceAsStream(filename);
            return is;
        }
    }
    public Image readImg(String filename, Hashtable scope) { try { InputStream is = getInputStream(filename, scope); Image img = Image.createImage(is); is.close(); return img; } catch (Exception e) { return Image.createImage(16, 16); } }
    

    public String read(String filename, Hashtable scope) {
        try {
            InputStream is = getInputStream(filename, scope);
            if (is == null) { return ""; }
            
            InputStreamReader reader = new InputStreamReader(is, "UTF-8");
            StringBuffer sb = new StringBuffer();
            int ch;
            while ((ch = reader.read()) != -1) { sb.append((char) ch); }
            reader.close();
            is.close();
            
            return filename.startsWith("/home/") ? sb.toString() : envVars(sb.toString(), scope);
        } catch (Exception e) { return ""; }
    }
    public String read(InputStream in, int chunkSize, boolean consume) {
        try {
            if (in == null) { return ""; }
            // A negative chunk size means "read the whole stream": /bin/lua and
            // the lua runtime use io.read(handle, -1) for that.
            if (chunkSize < 0) { consume = true; }
            if (consume) {
                InputStreamReader reader = new InputStreamReader(in, "UTF-8");
                StringBuffer sb = new StringBuffer();
                int ch;
                while ((ch = reader.read()) != -1) { sb.append((char) ch); }
                reader.close();
                
                return sb.toString();
            } else {
                byte[] buffer = new byte[chunkSize];
                int bytesRead = in.read(buffer, 0, chunkSize);
                if (bytesRead == -1) { return ""; }

                return new String(buffer, 0, bytesRead, "UTF-8");
            }
        } catch (Exception e) { return ""; }
    }   
    // |
    // |
    public String joinpath(String file, Hashtable scope) {
        String pwd = scope.containsKey("PWD") ? (String) scope.get("PWD") : "/";
    
        if (file.startsWith("/")) { return file; }
        
        String fullPath = pwd + file;

        Vector components = new Vector();
        String[] parts = split(fullPath, '/');
        
        for (int i = 0; i < parts.length; i++) {
            String part = parts[i];
            
            if (part.equals(".")) {
                continue;
            } else if (part.equals("..")) {
                if (components.size() > 0) {
                    if (!components.lastElement().equals("")) {
                        components.removeElementAt(components.size() - 1);
                    }
                }
            } else {
                components.addElement(part);
            }
        }

        if (components.size() == 0) { return "/"; }
        StringBuffer result = new StringBuffer();

        for (int i = 0; i < components.size(); i++) {
            String comp = (String) components.elementAt(i);
            if (i == 0 && comp.equals("")) { result.append("/"); } 
            else if (i > 0 || !comp.equals("")) {
                result.append(comp);
                if (i < components.size() - 1) { result.append("/"); }
            }
        }

        if (fullPath.endsWith("/") && !result.toString().endsWith("/")) {
            result.append("/");
        }
        
        return result.toString();
    }
    public String solvepath(String path, Hashtable scope) { 
        String root = scope.containsKey("ROOT") ? (String) scope.get("ROOT") : "";

        if (path == null) { return "/"; }
        else if (root.equals("/") || path.startsWith("/dev/") || path.startsWith("/mnt/") || path.startsWith("/proc/") || path.startsWith("/tmp/") || path.startsWith("/boot/") || path.equals("/boot")) { return path; }
        else if (path.startsWith("/")) { return root.endsWith("/") ? (root.length() > 1 ? root + path.substring(1) : root) : root + path; } return path;
    }
    public String redirect(String path) {
        if (path == null || path.length() == 0 || chroot == null || chroot.length() == 0) { return path; }
        if (path.equals(chroot) || path.startsWith(chroot + "/")) { return path; }
        if (path.equals("/boot") || path.startsWith("/boot/") || path.equals("/proc") || path.startsWith("/proc/") || path.equals("/tmp") || path.startsWith("/tmp/") || path.equals("/mnt") || path.startsWith("/mnt/") || path.equals("/dev") || path.startsWith("/dev/")) { return path; }
        String base = chroot.endsWith("/") ? chroot : chroot + "/";
        if (path.equals("/")) { return base; }
        return base + path.substring(1);
    }
    // |
    // | Base64 Utils
    public String encodeBase64(byte[] data) {
        String base64Chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        StringBuffer result = new StringBuffer();
        
        for (int i = 0; i < data.length; i += 3) {
            int b1 = data[i] & 0xFF;
            int b2 = (i + 1 < data.length) ? data[i + 1] & 0xFF : 0;
            int b3 = (i + 2 < data.length) ? data[i + 2] & 0xFF : 0;
            
            int triple = (b1 << 16) | (b2 << 8) | b3;
            
            result.append(base64Chars.charAt((triple >> 18) & 0x3F));
            result.append(base64Chars.charAt((triple >> 12) & 0x3F));
            
            if (i + 1 < data.length) { result.append(base64Chars.charAt((triple >> 6) & 0x3F)); } else { result.append('='); }
            if (i + 2 < data.length) { result.append(base64Chars.charAt(triple & 0x3F)); } else { result.append('='); }
        }
        
        return result.toString();
    }
    public byte[] decodeBase64(String data) {
        String base64Chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        
        StringBuffer clean = new StringBuffer();
        for (int i = 0; i < data.length(); i++) {
            char c = data.charAt(i);
            if (c != '\n' && c != '\r' && c != ' ' && c != '\t') {
                clean.append(c);
            }
        }
        data = clean.toString();
        
        if (data.length() % 4 != 0) { return null; }
        
        ByteArrayOutputStream baos = new ByteArrayOutputStream();
        
        for (int i = 0; i < data.length(); i += 4) {
            int[] sextets = new int[4];
            int padding = 0;
            
            for (int j = 0; j < 4; j++) {
                char c = data.charAt(i + j);
                if (c == '=') { 
                    padding++; 
                    sextets[j] = 0; 
                } else { 
                    sextets[j] = base64Chars.indexOf(c); 
                    if (sextets[j] < 0) { 
                        return null; 
                    } 
                }
            }
            
            int triple = (sextets[0] << 18) | (sextets[1] << 12) | (sextets[2] << 6) | sextets[3];
            
            baos.write((triple >> 16) & 0xFF);
            if (padding < 2) { baos.write((triple >> 8) & 0xFF); }
            if (padding < 1) { baos.write(triple & 0xFF); }
        }
        
        return baos.toByteArray();
    }
    // | 
    public boolean isPureText(byte[] data) { int textCount = 0, sampleSize = Math.min(data.length, 100); for (int i = 0; i < sampleSize; i++) { byte b = data[i]; if ((b >= 32 && b <= 126) || b == 9 || b == 10 || b == 13) { textCount++; } } return (textCount * 100) > (sampleSize * 95); }
    public boolean isEmpty(String filename) { return read(filename, globals).trim().length() == 0; }
    

    public static Hashtable vfsFiles = new Hashtable();
    private static final int VFS_INDEX_RECORD = 3, VFS_HASH_MOD = 97, VFS_RESERVED = 9;
    private static final String VFS_STORE_PREFIX = "OpenRMS-", VFS_PROTECTED_RECORD = "System file not modify";
    private int vfsWriteStore = 2;
    private boolean vfsReady = false;

    public int vfsDirIndex(String dir) {
        while (dir.length() > 1 && dir.endsWith("/")) { dir = dir.substring(0, dir.length() - 1); }
        if (dir.equals("/bin")) { return 3; }
        else if (dir.equals("/lib")) { return 4; }
        else if (dir.equals("/etc")) { return 5; }
        else if (dir.equals("/root")) { return 6; }
        else if (dir.equals("/boot")) { return 7; }
        else if (dir.equals("/dev") || dir.equals("/proc") || dir.equals("/tmp") || dir.equals("/home") || dir.equals("/mnt")) { return -1; }
        else if (dir.startsWith("/") && dir.length() > 1) {
            int h = dir.hashCode();
            if (h < 0) { h = -h; }
            return VFS_RESERVED + (h % VFS_HASH_MOD);
        }
        return -1;
    }
    // | (/home entries: `<name>` is a plain record store. A store with no
    // |  records is a folder (mkdir creates it empty; files always keep record
    // |  1), and everything inside a folder uses the paged stores above.)
    public boolean isHomeRootEntry(String path) {
        if (path == null || !path.startsWith("/home/")) { return false; }
        return path.indexOf('/', 6) < 0;
    }
    public boolean homeEntryExists(String name) {
        RecordStore rs = null;
        boolean exists = false;
        try { rs = RecordStore.openRecordStore(name, false); exists = true; }
        catch (Exception e) { exists = false; }
        finally { try { if (rs != null) { rs.closeRecordStore(); } } catch (Exception e) { } }
        return exists;
    }
    public boolean homeStoreIsDirectory(String name) {
        RecordStore rs = null;
        boolean directory = false;
        try { rs = RecordStore.openRecordStore(name, false); directory = rs.getNumRecords() == 0; }
        catch (Exception e) { directory = false; }
        finally { try { if (rs != null) { rs.closeRecordStore(); } } catch (Exception e) { } }
        return directory;
    }
    // | Direct children of the primary user's home are the legacy RMS record
    // | stores; everything else under /home uses the paged VFS stores.
    public String homeRmsName(String path) {
        String home = primaryHome();
        if (home == null || path == null || !path.startsWith(home)) { return null; }
        String rel = path.substring(home.length());
        while (rel.length() > 0 && rel.endsWith("/")) { rel = rel.substring(0, rel.length() - 1); }
        return rel.length() == 0 || rel.indexOf('/') >= 0 ? null : rel;
    }
    public boolean isHomeDirectory(String path) {
        if (path == null || !path.startsWith("/home/")) { return false; }
        String dir = normPermPath(path);
        if (dir.equals("/home") || dir.length() <= 6) { return false; }
        if (fs.containsKey(dir + "/")) { return true; }
        String home = primaryHome();
        if (home != null && dir.startsWith(home)) {
            String rel = dir.substring(home.length());
            if (rel.indexOf('/') < 0) { return homeStoreIsDirectory(rel); }
        }
        return false;
    }
    // | Mount one folder per user in /home/ from /etc/passwd, plus legacy
    // | RMS folder markers. The primary user's home is always mounted.
    public void restoreHomeDirs() {
        if (!fs.containsKey("/home/")) { Vector home = new Vector(); home.addElement(".."); fs.put("/home/", home); }

        for (Enumeration keys = passwdEntries.keys(); keys.hasMoreElements();) {
            String name = (String) keys.nextElement();
            String[] e = (String[]) passwdEntries.get(name);
            if (e == null || e.length < 5) { continue; }
            String home = normPermPath(e[4]);
            if (home.startsWith("/") && home.length() > 1) { mountDirPath(home + "/"); }
        }
        String principal = primaryHome();
        if (principal != null) { mountDirPath(principal); }

        String[] stores = null;
        try { stores = RecordStore.listRecordStores(); } catch (Exception e) { stores = null; }
        if (stores == null) { return; }

        for (int i = 0; i < stores.length; i++) {
            String name = stores[i];
            if (name == null || name.startsWith("OpenRMS") || name.indexOf('/') >= 0) { continue; }
            if (homeStoreIsDirectory(name)) { mountDirPath("/home/" + name + "/"); }
        }
    }
    // | (Writable directories: /tmp is RAM, /home is RMS-backed. Both are
    // |  listed through `fs` like the VFS mounts so cd/ls/rm work on them.)
    public int makeVirtualDir(String dir, int id) {
        if (dir == null || dir.length() == 0) { return 2; }
        while (dir.length() > 1 && dir.endsWith("/")) { dir = dir.substring(0, dir.length() - 1); }
        String key = dir + "/";

        if (fs.containsKey(key)) { return 128; }
        if (!canWrite(key, id)) { return 13; }
        if (dir.startsWith("/tmp/")) {
            String rel = dir.substring(5);
            if (rel.length() == 0) { return 2; }
            if (tmp.containsKey(rel)) { return 128; }
            mountDirPath(key);
            return 0;
        }
        if (dir.startsWith("/home/")) {
            String rel = dir.substring(6);
            if (rel.length() == 0) { return 2; }
            String home = primaryHome();
            boolean inPrimary = home != null && dir.startsWith(home);

            // Nested folders (and everything inside other users' homes) are
            // paged VFS directories; only legacy /home/<name> markers are RMS.
            if (rel.indexOf('/') >= 0 || inPrimary) {
                String parent = dir.substring(0, dir.lastIndexOf('/'));
                if (!isHomeDirectory(parent)) { return 127; }
                if (fs.containsKey(key)) { return 128; }
                registerVfsDir(key);
                return 0;
            }

            if (id != 0) { return 13; }
            if (fs.containsKey(key) || homeEntryExists(rel)) { return 128; }

            // An empty record store marks the folder: files always keep record
            // 1, and `ls /home` lists the marker with listRecordStores().
            // No `return` inside a try/finally: the MIDP preverifier fails on it.
            RecordStore rs = null;
            int status = 0;
            try { rs = RecordStore.openRecordStore(rel, true); }
            catch (Exception e) { status = 1; }
            if (rs != null) { try { rs.closeRecordStore(); } catch (Exception e) { } }
            if (status != 0) { return status; }

            mountDirPath(key);
            return 0;
        }
        return 5;
    }
    public void mountDirPath(String dir) {
        if (dir == null || !dir.startsWith("/") || !dir.endsWith("/") || dir.length() <= 1) { return; }
        if (!fs.containsKey(dir)) { Vector self = new Vector(); self.addElement(".."); fs.put(dir, self); }

        int base = dir.lastIndexOf('/', dir.length() - 2);
        String parent = base <= 0 ? "/" : dir.substring(0, base + 1);
        if (base > 0 && !fs.containsKey(parent)) {
            if (parent.equals("/tmp/") || parent.equals("/home/")) { Vector p = new Vector(); p.addElement(".."); fs.put(parent, p); }
            else { mountDirPath(parent); }
        }
        Vector struct = (Vector) fs.get(parent);
        if (struct != null) {
            String entry = dir.substring(dir.lastIndexOf('/', dir.length() - 2) + 1);
            if (!struct.contains(entry)) { struct.addElement(entry); }
        }
    }
    public int removeVirtualDir(String dir) {
        if (dir == null || dir.length() == 0) { return 2; }
        while (dir.length() > 1 && dir.endsWith("/")) { dir = dir.substring(0, dir.length() - 1); }
        String home = primaryHome();
        if (home != null && dir.equals(normPermPath(home))) { return 13; }
        String key = dir + "/";
        if (!fs.containsKey(key)) { return 127; }

        if (dir.startsWith("/tmp/")) {
            String prefix = dir.substring(5) + "/";
            Vector dead = new Vector();
            for (Enumeration e = tmp.keys(); e.hasMoreElements();) { String k = (String) e.nextElement(); if (k.startsWith(prefix)) { dead.addElement(k); } }
            for (int i = 0; i < dead.size(); i++) { tmp.remove(dead.elementAt(i)); }
        } else if (dir.startsWith("/home/")) {
            // Contents live in the paged stores; the folder itself is the empty
            // record store that `ls /home` lists.
            Vector mounts = new Vector();
            for (Enumeration e = fs.keys(); e.hasMoreElements();) { String k = (String) e.nextElement(); if (k.startsWith(key) && k.endsWith("/")) { mounts.addElement(k); } }

            clearVfsDirectory(key);
            for (int i = 0; i < mounts.size(); i++) { unpersistVfsMount((String) mounts.elementAt(i)); }

            String rel = dir.substring(6);
            if (rel.indexOf('/') < 0 && homeStoreIsDirectory(rel)) { try { RecordStore.deleteRecordStore(rel); } catch (Exception e) { } }
        }

        Vector nested = new Vector();
        for (Enumeration e = fs.keys(); e.hasMoreElements();) { String k = (String) e.nextElement(); if (k.startsWith(key)) { nested.addElement(k); } }
        for (int i = 0; i < nested.size(); i++) { fs.remove(nested.elementAt(i)); }
        fs.remove(key);

        int base = key.lastIndexOf('/', key.length() - 2);
        if (base > 0) {
            Vector parent = (Vector) fs.get(key.substring(0, base + 1));
            if (parent != null) { parent.removeElement(dir.substring(dir.lastIndexOf('/') + 1) + "/"); }
        }
        return 0;
    }
    private void loadVfs() {
        if (vfsReady) { return; }
        RecordStore rs = null;
        try {
            rs = RecordStore.openRecordStore("OpenRMS", true);
            while (rs.getNumRecords() < VFS_INDEX_RECORD) { rs.addRecord(new byte[0], 0, 0); }
            String index = new String(rs.getRecord(VFS_INDEX_RECORD));
            if (!index.startsWith("VFS3\n")) {
                rs.closeRecordStore(); rs = null;
                index = loadExternalVfsIndex();
                if (index != null && index.startsWith("VFS3\n")) {
                    rs = RecordStore.openRecordStore("OpenRMS", true);
                    byte[] data = index.getBytes(); rs.setRecord(VFS_INDEX_RECORD, data, 0, data.length);
                    rs.closeRecordStore(); rs = null;
                    try { RecordStore.deleteRecordStore("OpenRMS-VFS"); } catch (Exception e) { }
                }
            }
            if (index != null && index.startsWith("VFS3\n")) { loadVfsIndex(index); }
            else { rs = RecordStore.openRecordStore("OpenRMS", true); index = new String(rs.getRecord(VFS_INDEX_RECORD)); loadVfsIndex(index); }
            vfsReady = true;
        } catch (Exception e) { }
        finally { try { if (rs != null) { rs.closeRecordStore(); } } catch (Exception e) { } }
    }
    private String loadExternalVfsIndex() {
        String result = null;
        RecordStore rs = null;
        try { rs = RecordStore.openRecordStore("OpenRMS-VFS", false); if (rs.getNumRecords() > 0) { result = new String(rs.getRecord(1)); } }
        catch (Exception e) { }
        if (rs != null) { try { rs.closeRecordStore(); } catch (Exception e) { } }
        return result;
    }
    private void loadVfsIndex(String index) {
        if (index == null || !index.startsWith("VFS3\n")) { return; }
        String[] lines = split(index, '\n');
        for (int i = 1; i < lines.length; i++) {
            int tab = lines[i].lastIndexOf('\t'), previous = tab < 0 ? -1 : lines[i].lastIndexOf('\t', tab - 1);
            if (previous > 0) { try { vfsFiles.put(lines[i].substring(0, previous), lines[i].substring(previous + 1, tab) + "\t" + Integer.parseInt(lines[i].substring(tab + 1))); int store = Integer.parseInt(lines[i].substring(previous + 1, tab).substring(VFS_STORE_PREFIX.length())); if (store > vfsWriteStore) { vfsWriteStore = store; } } catch (Exception e) { } }
        }
    }
    private void prepareVfsStore(RecordStore rs) throws Exception { if (rs.getNumRecords() == 0) { byte[] marker = VFS_PROTECTED_RECORD.getBytes(); rs.addRecord(marker, 0, marker.length); } }
    private boolean addVfsFile(String path, byte[] data) {
        int store = vfsWriteStore;
        while (true) {
            RecordStore rs = null;
            int records = -1;
            try {
                rs = RecordStore.openRecordStore(VFS_STORE_PREFIX + store, true);
                records = rs.getNumRecords();
                prepareVfsStore(rs);
                int record = rs.addRecord(data, 0, data.length);
                vfsFiles.put(path, VFS_STORE_PREFIX + store + "\t" + record);
                vfsWriteStore = store;
                rs.closeRecordStore();
                return true;
            } catch (Exception e) {
                try { if (rs != null) { rs.closeRecordStore(); } } catch (Exception ignored) { }
                if (!(e instanceof RecordStoreFullException) || records == 0) { return false; }
                store++;
                vfsWriteStore = store;
            }
        }
    }
    private String[] vfsLocation(String path) { String location = (String) vfsFiles.get(path); return location == null ? null : split(location, '\t'); }
    private void saveVfsIndex() throws Exception { RecordStore rs = null; try { rs = RecordStore.openRecordStore("OpenRMS", true); StringBuffer out = new StringBuffer("VFS3\n"); for (Enumeration e = vfsFiles.keys(); e.hasMoreElements();) { String path = (String) e.nextElement(); out.append(path).append('\t').append(vfsFiles.get(path)).append('\n'); } byte[] data = out.toString().getBytes(); rs.setRecord(VFS_INDEX_RECORD, data, 0, data.length); } finally { try { if (rs != null) { rs.closeRecordStore(); } } catch (Exception e) { } } }
    public byte[] readVfsFile(String path) {
        RecordStore rs = null;
        try {
            loadVfs();
            String[] location = vfsLocation(path);
            if (location == null || location.length != 2) { return null; }
            rs = RecordStore.openRecordStore(location[0], false);
            byte[] data = rs.getRecord(Integer.parseInt(location[1]));
            rs.closeRecordStore();
            return data;
        } catch (Exception e) {
            try { if (rs != null) { rs.closeRecordStore(); } } catch (Exception ignored) { }
            return null;
        }
    }
    public int writeVfsFile(String path, byte[] data) {
        RecordStore rs = null;
        try {
            loadVfs();
            String[] location = vfsLocation(path);
            if (location == null) { if (!addVfsFile(path, data)) { return 1; } }
            else {
                rs = RecordStore.openRecordStore(location[0], false);
                try { rs.setRecord(Integer.parseInt(location[1]), data, 0, data.length); }
                catch (RecordStoreFullException e) { rs.closeRecordStore(); rs = null; if (!addVfsFile(path, data)) { return 1; } }
            }
            saveVfsIndex();
            return 0;
        } catch (Exception e) {
            try { if (rs != null) { rs.closeRecordStore(); } } catch (Exception ignored) { }
            return 1;
        }
    }
    public int deleteVfsFile(String path) {
        RecordStore rs = null;
        try {
            loadVfs();
            String[] location = vfsLocation(path);
            if (location == null || location.length != 2) { return 5; }
            rs = RecordStore.openRecordStore(location[0], false);
            rs.setRecord(Integer.parseInt(location[1]), new byte[0], 0, 0);
            vfsFiles.remove(path);
            saveVfsIndex();
            rs.closeRecordStore();
            return 0;
        } catch (Exception e) {
            try { if (rs != null) { rs.closeRecordStore(); } } catch (Exception ignored) { }
            return 1;
        }
    }
    public void clearVfsDirectory(String dir) { loadVfs(); Vector paths = new Vector(); for (Enumeration e = vfsFiles.keys(); e.hasMoreElements();) { String path = (String) e.nextElement(); if (path.startsWith(dir)) { paths.addElement(path); } } for (int i = 0; i < paths.size(); i++) { deleteVfsFile((String) paths.elementAt(i)); } }
    public Vector listVfsFiles(String dir) { loadVfs(); Vector out = new Vector(); for (Enumeration e = vfsFiles.keys(); e.hasMoreElements();) { String path = (String) e.nextElement(); if (path.startsWith(dir)) { String rest = path.substring(dir.length()); if (rest.indexOf('/') < 0) { out.addElement(rest); } } } return out; }
    public void registerVfsDir(String dir) {
        mountVfsDir(dir);
        if (dir != null && dir.startsWith("/") && dir.endsWith("/") && (dir.lastIndexOf('/', dir.length() - 2) > 0 || vfsDirIndex(dir) >= VFS_RESERVED)) { persistVfsMount(dir); }
    }
    public void mountVfsDir(String dir) {
        if (dir == null || !dir.startsWith("/") || !dir.endsWith("/")) { return; }
        if (!fs.containsKey(dir)) { Vector self = new Vector(); self.addElement(".."); fs.put(dir, self); }

        int base = dir.lastIndexOf('/', dir.length() - 2);
        String parent = base <= 0 ? "/" : dir.substring(0, base + 1);
        Vector struct = (Vector) fs.get(parent);
        if (struct == null && !parent.equals("/")) { mountVfsDir(parent); struct = (Vector) fs.get(parent); }
        if (struct != null) {
            String entry = dir.substring(base + 1, dir.length() - 1) + "/";
            if (!struct.contains(entry)) { struct.addElement(entry); }
        }
    }
    public void persistVfsMount(String dir) {
        try {
            String mount = dir.trim();
            String cfg = read("/etc/vfs.conf", globals);
            if (cfg.indexOf(mount) == -1) { write("/etc/vfs.conf", cfg.length() == 0 ? mount : cfg + "\n" + mount, 0, globals); }
        } catch (Exception e) { }
    }
    public void unpersistVfsMount(String dir) {
        try {
            String mount = dir.trim();
            String cfg = read("/etc/vfs.conf", globals);
            if (cfg == null || cfg.indexOf(mount) == -1) { return; }
            String[] lines = split(cfg, '\n');
            String out = "";
            for (int i = 0; i < lines.length; i++) {
                String line = lines[i].trim();
                if (line.length() > 0 && !line.startsWith(mount)) {
                    out += (out.length() == 0 ? "" : "\n") + line;
                }
            }
            if (!out.equals(cfg)) { write("/etc/vfs.conf", out, 0, globals); }
        } catch (Exception e) { }
    }
    public void restoreVfsMounts() {
        try {
            String cfg = read("/etc/vfs.conf", globals);
            if (cfg == null || cfg.length() == 0) { return; }
            String[] lines = split(cfg, '\n');
            for (int i = 0; i < lines.length; i++) {
                String d = lines[i].trim();
                if (d.length() == 0) { continue; }
                if (!d.endsWith("/")) { d = d + "/"; }
                mountVfsDir(d);
            }
        } catch (Exception e) { }
    }
    
    // The scope keeps the real numeric uid under "_UID" (set by the Lua
    // interpreter whenever a process/uid is created or changed). "USER" stays
    // the login name for whoami/labels, but permission checks must follow the
    // uid: a shell started as root but named "lima" must still read /proc/1.
    
    // | (/proc virtual filesystem)
    public String[] procFiles() { return new String[] { "cpuinfo", "loadavg", "meminfo", "uptime", "version" }; }
    public Vector procEntries(int uid) {
        Vector out = new Vector();
        for (Enumeration keys = sys.keys(); keys.hasMoreElements();) {
            String pid = (String) keys.nextElement();
            Process p = (Process) sys.get(pid);
            if (p == null) { continue; }
            if (uid == 0 || p.uid == uid) { out.addElement(pid + "/"); }
        }
        return out;
    }
    public Vector procDirEntries(String path, int uid) {
        Vector out = new Vector();
        if (path == null || path.length() == 0) { return out; }
        String[] parts = split(path, '/');
        if (parts.length == 0) { return out; }
        Process p = (Process) sys.get(parts[0]);
        if (p == null || (uid != 0 && p.uid != uid)) { return out; }
        if (parts.length == 1) {
            out.addElement("cmdline"); out.addElement("comm"); out.addElement("cwd");
            out.addElement("environ"); out.addElement("exe"); out.addElement("fd/");
            out.addElement("io"); out.addElement("limits"); out.addElement("stat");
            out.addElement("statm"); out.addElement("status"); out.addElement("uptime");
        }
        else if (parts.length == 2 && parts[1].equals("fd")) {
            out.addElement("0"); out.addElement("1"); out.addElement("2");
        }
        return out;
    }
    public String readProc(String path, int uid) {
        if (path == null || !path.startsWith("/proc/")) { return null; }
        String rest = path.substring(6);
        if (rest.length() == 0) { return null; }
        String[] parts = split(rest, '/');
        if (parts.length == 0) { return null; }

        String top = parts[0];
        if (parts.length == 1) {
            if (top.equals("uptime")) { return "" + ((System.currentTimeMillis() - uptime) / 1000); }
            else if (top.equals("version")) { return "OpenTTY " + build + " (J2ME Lua)"; }
            else if (top.equals("loadavg")) { return "0.00 0.00 0.00 1/" + sys.size() + " " + sys.size(); }
            else if (top.equals("meminfo")) {
                return "MemTotal:      " + (runtime.totalMemory() / 1024) + " kB\nMemFree:       " + (runtime.freeMemory() / 1024) + " kB\nMemAvailable:  " + (runtime.freeMemory() / 1024) + " kB";
            }
            else if (top.equals("cpuinfo")) { return "processor\t: 0\nmodel name\t: J2ME Virtual CPU\nvendor_id\t: OpenTTY\n"; }
            return null;
        }

        String pidStr = top, file = parts[1];
        Process p = (Process) sys.get(pidStr);
        if (p == null) { return null; }
        if (uid != 0 && p.uid != uid) { return null; }

        long s = (System.currentTimeMillis() - p.startTime) / 1000;
        String ppid = p.parentPid != null ? p.parentPid : (p.pid.equals("1") ? "0" : "1");
        String state = p.exited ? "Z (zombie)" : "R (running)";
        if (file.equals("status")) {
            return "Name:\t" + p.name + "\nState:\t" + state + "\nPid:\t" + p.pid
                + "\nPPid:\t" + ppid + "\nUid:\t" + p.uid + "\t" + p.uid + "\t" + p.uid + "\t" + p.uid
                + "\nGid:\t" + p.uid + "\t" + p.uid + "\t" + p.uid + "\t" + p.uid
                + "\nVmPeak:\t    " + (runtime.totalMemory() / 1024) + " kB"
                + "\nVmSize:\t    " + (runtime.totalMemory() / 1024) + " kB"
                + "\nVmRSS:\t    " + ((runtime.totalMemory() - runtime.freeMemory()) / 1024) + " kB"
                + "\nUtime:\t" + s + "\nStime:\t0\nPriority:\t" + p.priority
                + "\nNice:\t" + (p.priority - 10) + "\nThreads:\t1\nOwner:\t" + p.owner
                + "\nvoluntary_ctxt_switches:\t" + s + "\nnonvoluntary_ctxt_switches:\t0";
        }
        else if (file.equals("cmdline")) {
            String cmd = p.cmd != null && p.cmd.length() > 0 ? p.cmd : (p.name != null ? p.name : "");
            String[] argv = split(cmd, ' ');
            StringBuffer out = new StringBuffer();
            for (int i = 0; i < argv.length; i++) {
                if (argv[i].length() == 0) { continue; }
                out.append(argv[i]).append('\0');
            }
            return out.toString();
        }
        else if (file.equals("comm")) { return p.name != null ? p.name : ""; }
        else if (file.equals("cwd")) {
            String pwd = p.scope == null ? null : (String) p.scope.get("PWD");
            return (pwd == null ? "/" : pwd) + "\n";
        }
        else if (file.equals("exe")) {
            String cmd = p.cmd != null ? p.cmd : "";
            String[] argv = split(cmd, ' ');
            return argv.length > 0 && argv[0].startsWith("/") ? argv[0] : "/bin/" + (p.name != null ? p.name : "init");
        }
        else if (file.equals("environ")) {
            Hashtable env = scopeEnv(p.scope);
            StringBuffer out = new StringBuffer();
            if (env != null) {
                for (Enumeration keys = env.keys(); keys.hasMoreElements();) {
                    String key = (String) keys.nextElement();
                    Object val = env.get(key);
                    out.append(key).append('=').append(val == null ? "" : String.valueOf(val)).append('\0');
                }
            }
            if (p.scope != null) {
                for (int i = 0; i < 3; i++) {
                    String key = i == 0 ? "USER" : i == 1 ? "PWD" : "HOME";
                    Object val = p.scope.get(key);
                    if (val != null && (env == null || !env.containsKey(key))) {
                        out.append(key).append('=').append(String.valueOf(val)).append('\0');
                    }
                }
            }
            return out.toString();
        }
        else if (file.equals("stat")) {
            return p.pid + " (" + (p.name != null ? p.name : "") + ") " + (p.exited ? "Z" : "R") + " " + ppid
                + " " + p.uid + " " + p.uid + " 0 0 0 0 " + s + " 0 0 " + s + " 0 0 " + p.priority;
        }
        else if (file.equals("statm")) {
            long used = (runtime.totalMemory() - runtime.freeMemory()) / 4096;
            return used + " " + used + " 0 0 0 0 0";
        }
        else if (file.equals("io")) {
            return "rchar: 0\nwchar: 0\nsyscr: 0\nsyscw: 0\nread_bytes: 0\nwrite_bytes: 0";
        }
        else if (file.equals("limits")) {
            return "Max cpu time           unlimited  unlimited  seconds\n"
                + "Max file size           unlimited  unlimited  bytes\n"
                + "Max data size           unlimited  unlimited  bytes\n"
                + "Max stack size          1048576    unlimited  bytes\n"
                + "Max open files          64         64         files\n"
                + "Max memory size         unlimited  unlimited  bytes";
        }
        else if (file.equals("uptime")) { return "" + s + "\n"; }
        else if (file.equals("fd") && parts.length >= 3) {
            String fd = parts[2];
            if (fd.equals("0")) { return "/dev/stdin"; }
            else if (fd.equals("1")) { return "/dev/stdout"; }
            else if (fd.equals("2")) { return "/dev/stderr"; }
        }
        return null;
    }
}
// |
// Process
class Process {
    private OpenTTY midlet = null;
    private Hashtable elfArgs;
    public String name, owner, pid, parentPid, cmd;
    public Hashtable scope, db = new Hashtable(), net = new Hashtable();
    public final long startTime;
    public int uid = 1000, priority = DEFAULT_PRIORITY, exitStatus = 0;
    public boolean exited = false;

    public static final int MIN_PRIORITY = 0, DEFAULT_PRIORITY = 10, MAX_PRIORITY = 20;

    public Object stdout, stderr;
    public Object handler = null, sighandler = null;
    public Displayable screen = null;
    public Lua lua = null;
    public ELF elf = null;

    public Process(OpenTTY midlet, String name, String command, String owner, int uid, String pid, Object stdout, Hashtable scope) { this.lua = new Lua(midlet, uid, pid, this, stdout, scope); this.name = name; this.owner = owner; this.uid = uid; this.pid = pid; this.stdout = stdout; this.stderr = stdout; this.scope = scope; this.startTime = System.currentTimeMillis(); }
    public Process(OpenTTY midlet, String name, String command, String owner, int uid, String pid, Object stdout, Hashtable args, Hashtable scope) { this.midlet = midlet; this.elfArgs = args; this.name = name; this.owner = owner; this.uid = uid; this.pid = pid; this.stdout = stdout; this.stderr = stdout; this.scope = scope; this.startTime = System.currentTimeMillis(); }

    public ELF getELF() { if (elf == null) { elf = new ELF(midlet, elfArgs, stdout, scope, uid, pid, this); } return elf; }

    public String toString() { return "{ name=" + name + ", owner=" + owner + ", uid=" + uid + ", pid=" + pid + ", ppid=" + parentPid + ", " + (lua != null ? "lua=" + lua + ", " : elf != null ? "elf=" + elf + ", " : "") + (handler != null ? "handler=" + handler + ", " : "") + "priority=" + priority + ", scope=" + scope + ", db=" + db + " }"; }
}
// |
// | 10k commits
// Goodbye 2025
// Goodbye 2026
// EOF
