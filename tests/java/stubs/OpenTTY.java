import java.util.Enumeration;
import java.util.Hashtable;
import java.util.Vector;
import javax.microedition.lcdui.Display;
import java.io.InputStream;

public class OpenTTY {
    public static final boolean ELF_LITE = false;
    public String username = "root", build = "1.18.2";
    public int memory_size = 512;
    public boolean debug = false;
    public int lastID = 1000;
    public Display display = new Display();
    public Hashtable fs = new Hashtable(), sys = new Hashtable(), exited = new Hashtable(), tmp = new Hashtable(), graphics = new Hashtable(), globals = new Hashtable();
    { globals.put("ENV", new Hashtable()); }
    public Object shell;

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
    public Hashtable cloneScope(Hashtable src) {
        Hashtable dst = new Hashtable();
        for (Enumeration e = src.keys(); e.hasMoreElements();) {
            Object k = e.nextElement(), v = src.get(k);
            if (k.equals("ENV") && v instanceof Hashtable) {
                Hashtable env = new Hashtable(), srcEnv = (Hashtable) v;
                for (Enumeration ek = srcEnv.keys(); ek.hasMoreElements();) { Object key = ek.nextElement(); env.put(key, srcEnv.get(key)); }
                dst.put(k, env);
            } else { dst.put(k, v); }
        }
        if (!dst.containsKey("ENV")) { dst.put("ENV", new Hashtable()); }
        return dst;
    }
    public String genpid() { return "999"; }
    public String getUser(int uid) { return "root"; }
    public int getCallerUid(Hashtable scope) { return 0; }
    public String hostName() { return "localhost"; }
    public String hostName(Hashtable scope) { return "localhost"; }
    public String getAppProperty(String key) {
        Hashtable env = scopeEnv(globals);
        Object value = key == null ? null : (env == null ? null : env.get(key));
        return value != null ? value.toString() : (key == null ? null : System.getProperty(key, null));
    }
    public void print(String message, Object stdout, int id, Hashtable scope, boolean newLine) { }
    public void print(String message, Object stdout, int id, Hashtable scope) { }
    public void print(String message, Object stdout) { }
    public InputStream getInputStream(String filename, Hashtable scope) throws Exception { return null; }
    public String read(String filename, Hashtable scope) { return ""; }
    public int write(String filename, String data, int id, Hashtable scope) { return 0; }
    public int write(String filename, byte[] data, int id, Hashtable scope) { return 0; }
    public int deleteFile(String filename, int id, Hashtable scope) { return 0; }
    public boolean isPureText(byte[] data) { return false; }
    public int vfsDirIndex(String dir) { return -1; }
    public Vector listVfsFiles(String dir) { return new Vector(); }
    // Mirrors the real helper: a mounted /home folder is a directory.
    public boolean isHomeDirectory(String path) {
        if (path == null || !path.startsWith("/home/")) { return false; }
        String dir = path;
        while (dir.length() > 1 && dir.endsWith("/")) { dir = dir.substring(0, dir.length() - 1); }
        if (dir.length() <= 6) { return false; }
        return fs.containsKey(dir + "/");
    }
    public String[] procFiles() { return new String[0]; }
    public Vector procEntries(int uid) { return new Vector(); }
    public Vector procDirEntries(String pidStr, int uid) { return new Vector(); }
    public void showTaskManager() { }
    public void showTaskManager(int callerUid) { }
    public void destroyApp(boolean unconditional) { }

    public javax.microedition.lcdui.Image readImg(String filename, Hashtable scope) { return new javax.microedition.lcdui.Image(); }

    public String joinpath(String file, Hashtable scope) {
        String pwd = scope.containsKey("PWD") ? (String) scope.get("PWD") : "/";
        if (file.startsWith("/")) { return file; }
        String fullPath = pwd + file;
        Vector components = new Vector();
        String[] parts = split(fullPath, '/');
        for (int i = 0; i < parts.length; i++) {
            String part = parts[i];
            if (part.equals(".")) { continue; }
            else if (part.equals("..")) {
                if (components.size() > 0) { if (!components.lastElement().equals("")) { components.removeElementAt(components.size() - 1); } }
            } else { components.addElement(part); }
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
        if (fullPath.endsWith("/") && !result.toString().endsWith("/")) { result.append("/"); }
        return result.toString();
    }

    public String[] split(String content, char div) {
        Vector v = new Vector();
        StringBuffer cur = new StringBuffer();
        for (int i = 0; i < content.length(); i++) {
            if (content.charAt(i) == div) { v.addElement(cur.toString()); cur = new StringBuffer(); }
            else { cur.append(content.charAt(i)); }
        }
        v.addElement(cur.toString());
        String[] r = new String[v.size()];
        for (int i = 0; i < v.size(); i++) { r[i] = (String) v.elementAt(i); }
        return r;
    }
}