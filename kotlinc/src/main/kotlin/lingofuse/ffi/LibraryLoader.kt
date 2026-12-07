package lingofuse.ffi

import lingofuse.errors.LingoFuseException
import java.lang.foreign.Arena
import java.lang.foreign.SymbolLookup
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths
import java.util.Locale

/**
 * Resolves and loads the native LingoFuse shared library exactly once.
 *
 * ## Why a custom loader instead of `System.loadLibrary`
 *
 * `System.loadLibrary` can only load a JNI library and is bound to
 * `java.library.path`. The LingoFuse library is a plain C-ABI DLL/SO/DYLIB
 * with no JNI entry points, so it is loaded through
 * [SymbolLookup.libraryLookup], which returns a handle bundle that the FFM
 * linker can build downcall handles from.
 *
 * ## Search order
 *
 * The order is deliberate: the most explicit source wins, and every fallback
 * is a plain "file next to the process" style lookup so that a copy of this
 * directory keeps working after it is moved.
 *
 *  1. `-Dlingofuse.library=<full path to the shared library>` or the
 *     `LINGOFUSE_LIBRARY` environment variable - explicit file. This is what the
 *     scripts in this directory use: the environment form because PowerShell and
 *     cmd both mangle `-D...` arguments that contain a dot.
 *  2. `-Dlingofuse.library.dir=<directory>` or `LINGOFUSE_LIBRARY_DIR` -
 *     explicit directory.
 *  3. The platform loader search path (`PATH` / `LD_LIBRARY_PATH` /
 *     `DYLD_LIBRARY_PATH`), i.e. a plain `libraryLookup("LingoFuse64.dll")`.
 *  4. The current working directory, and its `bin` subdirectory.
 *  5. Each ancestor of the working directory, looking for `Binary\<name>` -
 *     this covers the LingoFuse repository layout without hard-coding a
 *     drive letter.
 *
 * ## Lifetime
 *
 * The library is opened inside [Arena.global], which is never closed. Every
 * downcall handle built from it stays valid for the whole process lifetime,
 * and the native library must not be unloaded while those handles exist.
 */
object LibraryLoader {

    /** System property naming the shared library file to load. */
    const val PROPERTY_LIBRARY: String = "lingofuse.library"

    /** System property naming a directory that contains the shared library. */
    const val PROPERTY_LIBRARY_DIR: String = "lingofuse.library.dir"

    /**
     * Environment variable naming the shared library file to load.
     *
     * The environment form exists because it survives shell quoting rules that
     * mangle `-D...` arguments (PowerShell and cmd both do), and because a
     * launcher script can export it once for every child process.
     */
    const val ENV_LIBRARY: String = "LINGOFUSE_LIBRARY"

    /** Environment variable naming a directory that contains the shared library. */
    const val ENV_LIBRARY_DIR: String = "LINGOFUSE_LIBRARY_DIR"

    /** How many parent directories of the working directory are probed. */
    private const val MAX_PARENT_PROBES: Int = 6

    /**
     * Returns the shared library file name for the host platform.
     *
     * The bitness is taken from `os.arch`. LingoFuse ships `LingoFuse64.dll`
     * and `LingoFuse32.dll` side by side, so the choice must be explicit.
     */
    fun platformFileName(): String {
        val os = System.getProperty("os.name", "").lowercase(Locale.ROOT)
        val arch = System.getProperty("os.arch", "").lowercase(Locale.ROOT)
        if (os.contains("win")) {
            val is64 = arch.contains("64") || arch == "amd64" || arch == "aarch64"
            return if (is64) "LingoFuse64.dll" else "LingoFuse32.dll"
        }
        if (os.contains("mac") || os.contains("darwin")) {
            return "liblingofuse.dylib"
        }
        return "liblingofuse.so"
    }

    /**
     * Every candidate path that [load] will try, in order, after the explicit
     * file names from [PROPERTY_LIBRARY] / [ENV_LIBRARY]. Exposed for the
     * `check-env` style diagnostics.
     */
    fun candidatePaths(): List<Path> {
        val fileName = platformFileName()
        val out = ArrayList<Path>()

        val propertyDir = System.getProperty(PROPERTY_LIBRARY_DIR)
        if (!propertyDir.isNullOrBlank()) {
            out.add(Paths.get(propertyDir, fileName))
        }
        val envDir = System.getenv(ENV_LIBRARY_DIR)
        if (!envDir.isNullOrBlank()) {
            out.add(Paths.get(envDir, fileName))
        }

        val cwd = Paths.get(System.getProperty("user.dir", ".")).toAbsolutePath()
        out.add(cwd.resolve(fileName))
        out.add(cwd.resolve("bin").resolve(fileName))

        var parent: Path? = cwd
        var probes = 0
        while (parent != null && probes < MAX_PARENT_PROBES) {
            out.add(parent.resolve("Binary").resolve(fileName))
            out.add(parent.resolve(fileName))
            parent = parent.parent
            probes++
        }
        return out
    }

    /** Explicit full paths to try first, property before environment. */
    private fun explicitFileCandidates(): List<Path> {
        val out = ArrayList<Path>(2)
        val property = System.getProperty(PROPERTY_LIBRARY)
        if (!property.isNullOrBlank()) out.add(Paths.get(property))
        val env = System.getenv(ENV_LIBRARY)
        if (!env.isNullOrBlank()) out.add(Paths.get(env))
        return out
    }

    /**
     * The loaded library handle bundle.
     *
     * Initialised on first access. A failure here is fatal for the whole
     * binding, and the message lists every attempted location so the operator
     * can fix it without reading source code.
     */
    val lookup: SymbolLookup by lazy { load() }

    /** The absolute path that [lookup] was actually loaded from, if known. */
    @Volatile
    var resolvedPath: Path? = null
        private set

    private fun load(): SymbolLookup {
        val arena = Arena.global()
        val fileName = platformFileName()
        val errors = ArrayList<String>()

        // 1. Explicit file: system property first, then environment variable.
        for (candidate in explicitFileCandidates()) {
            if (!Files.isRegularFile(candidate)) {
                errors.add("explicit path points to a missing file: $candidate")
                continue
            }
            try {
                val symbolLookup = SymbolLookup.libraryLookup(candidate, arena)
                resolvedPath = candidate.toAbsolutePath()
                return symbolLookup
            } catch (t: Throwable) {
                errors.add("$candidate: ${t.message}")
            }
        }

        // 2. Explicit directory and the repository-layout candidates.
        for (candidate in candidatePaths()) {
            if (!Files.isRegularFile(candidate)) continue
            try {
                val symbolLookup = SymbolLookup.libraryLookup(candidate, arena)
                resolvedPath = candidate.toAbsolutePath()
                return symbolLookup
            } catch (t: Throwable) {
                errors.add("$candidate: ${t.message}")
            }
        }

        // 3. Platform loader search path. Kept last because on Windows this
        //    silently picks up whatever DLL happens to sit on PATH, which is
        //    usually not what a test run wants.
        try {
            val symbolLookup = SymbolLookup.libraryLookup(fileName, arena)
            return symbolLookup
        } catch (t: Throwable) {
            errors.add("system loader path ($fileName): ${t.message}")
        }

        val report = StringBuilder()
        report.append("Failed to load the LingoFuse native library '")
            .append(fileName).append("'.").append(System.lineSeparator())
        report.append("Searched:")
            .append(System.lineSeparator())
        if (errors.isEmpty()) {
            report.append("  (no candidate existed)").append(System.lineSeparator())
        } else {
            for (e in errors) {
                report.append("  - ").append(e).append(System.lineSeparator())
            }
        }
        report.append("Fix: pass -D").append(PROPERTY_LIBRARY)
            .append("=<path to ").append(fileName).append(">")
            .append(", or set ").append(ENV_LIBRARY).append("=<path to ").append(fileName).append(">")
            .append(", or copy the library next to the working directory.")
        throw LingoFuseException(report.toString())
    }
}
