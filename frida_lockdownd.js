// frida_lockdownd.js
// On PC:  frida -U -n lockdownd -l frida_lockdownd.js
// Prints whether DCPTweak is loaded and logs MGCopyAnswer calls live.

console.log("=== modules ===");
Process.enumerateModules().forEach(function (m) {
    if (/DCPTweak|substrate|Substrate|ellekit|hooker|MobileSubstrate/i.test(m.path)) {
        console.log("LOADED: " + m.path + "  base=" + m.base);
    }
});

var mg = Module.findExportByName(null, "MGCopyAnswer");
console.log("MGCopyAnswer: " + mg);

if (mg) {
    Interceptor.attach(mg, {
        onEnter: function (args) {
            try {
                this.key = ObjC.Object(args[0]).toString();
            } catch (e) {
                this.key = "?";
            }
        },
        onLeave: function (retval) {
            if (retval.isNull()) return;
            try {
                var v = new ObjC.Object(retval);
                console.log("MGCopyAnswer(" + this.key + ") => " + v.toString());
            } catch (e) {
                console.log("MGCopyAnswer(" + this.key + ") => non-objc");
            }
        }
    });
}

var io = Module.findExportByName(null, "IORegistryEntryCreateCFProperty");
if (io) {
    Interceptor.attach(io, {
        onEnter: function (args) {
            try {
                this.key = ObjC.Object(args[1]).toString();
            } catch (e) {
                this.key = "?";
            }
        },
        onLeave: function (retval) {
            if (retval.isNull()) return;
            try {
                console.log("IOReg(" + this.key + ") => " + new ObjC.Object(retval).toString());
            } catch (e) {}
        }
    });
}

console.log("=== attached, waiting for calls (open AIDA64 now) ===");
