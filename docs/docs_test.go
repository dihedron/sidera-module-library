// Package docs holds the tests that keep the module manuals complete
// (sidera's .specs/sidera-docs.md §4): each module has manual.adoc, which
// names every public function of its .star files and every field of its
// settings; build.sh sets them as PDFs.
package docs

import (
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"testing"

	"go.starlark.net/syntax"
)

// root is the library's root, from docs/.
const root = ".."

// skipped are the directories that hold no module.
var skipped = []string{".git", ".github", ".sidera", "build", "docs", "lab"}

// read is the text of a file, with LF line ends: a Windows checkout may turn
// them into CRLF.
func read(t *testing.T, name string) string {
	t.Helper()
	b, err := os.ReadFile(name)
	if err != nil {
		t.Fatal(err)
	}
	return strings.ReplaceAll(string(b), "\r\n", "\n")
}

// modules maps each module's directory, relative to the root, to its .star
// files but the tests. A module is the nearest directory above a .star file
// that has a README.md, below the root.
func modules(t *testing.T) map[string][]string {
	t.Helper()
	out := map[string][]string{}
	err := filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(root, path)
		if d.IsDir() {
			if slices.Contains(skipped, rel) {
				return filepath.SkipDir
			}
			return nil
		}
		if !strings.HasSuffix(path, ".star") || strings.HasSuffix(path, "_test.star") {
			return nil
		}
		dir := filepath.Dir(rel)
		for dir != "." {
			if _, err := os.Stat(filepath.Join(root, dir, "README.md")); err == nil {
				out[filepath.ToSlash(dir)] = append(out[filepath.ToSlash(dir)], path)
				return nil
			}
			dir = filepath.Dir(dir)
		}
		t.Errorf("%s belongs to no module: no README.md above it", rel)
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(out) < 5 {
		t.Fatalf("only %d modules: %v", len(out), out)
	}
	return out
}

// parse reads a .star file as Starlark.
func parse(t *testing.T, path string) *syntax.File {
	t.Helper()
	opts := syntax.FileOptions{Set: true, While: false, TopLevelControl: true, GlobalReassign: false}
	f, err := opts.Parse(path, read(t, path), 0)
	if err != nil {
		t.Fatal(err)
	}
	return f
}

// manual is the text of a module's manual.
func manual(t *testing.T, module string) string {
	t.Helper()
	return read(t, filepath.Join(root, filepath.FromSlash(module), "manual.adoc"))
}

// named fails for each name that the manual does not hold in backquotes.
func named(t *testing.T, module, what string, names []string) {
	t.Helper()
	text := manual(t, module)
	for _, n := range names {
		if !strings.Contains(text, "`"+n+"`") && !strings.Contains(text, "`"+n+"(") {
			t.Errorf("%s/manual.adoc does not name the %s `%s`", module, what, n)
		}
	}
}

// Every module has a manual, which build.sh builds as the others.
func TestEveryModuleHasAManual(t *testing.T) {
	for m := range modules(t) {
		if _, err := os.Stat(filepath.Join(root, filepath.FromSlash(m), "manual.adoc")); err != nil {
			t.Errorf("module %s has no manual.adoc", m)
		}
	}
	if !strings.Contains(read(t, "build.sh"), "manual.adoc") {
		t.Error("build.sh does not build the manuals")
	}
}

// Every public function of a module, a top-level def whose name does not
// start with _, is named in its manual.
func TestFunctionsNamed(t *testing.T) {
	for m, files := range modules(t) {
		var names []string
		for _, f := range files {
			for _, s := range parse(t, f).Stmts {
				if d, ok := s.(*syntax.DefStmt); ok && !strings.HasPrefix(d.Name.Name, "_") {
					names = append(names, d.Name.Name)
				}
			}
		}
		if len(names) == 0 {
			t.Errorf("module %s has no public function", m)
		}
		named(t, m, "function", names)
	}
}

// settingsFunction is a function whose parameters are a module's settings.
var settingsFunction = regexp.MustCompile(`^([a-z]+_)?settings$`)

// Every parameter of a course (the keys of PARAMS = params(...)) and every
// field of a settings function is named in its manual.
func TestSettingsNamed(t *testing.T) {
	for m, files := range modules(t) {
		var names []string
		for _, f := range files {
			for _, s := range parse(t, f).Stmts {
				switch s := s.(type) {
				case *syntax.AssignStmt:
					id, ok := s.LHS.(*syntax.Ident)
					call, isCall := s.RHS.(*syntax.CallExpr)
					if !ok || id.Name != "PARAMS" || !isCall {
						continue
					}
					for _, a := range call.Args {
						if kw, ok := a.(*syntax.BinaryExpr); ok && kw.Op == syntax.EQ {
							names = append(names, kw.X.(*syntax.Ident).Name)
						}
					}
				case *syntax.DefStmt:
					if !settingsFunction.MatchString(s.Name.Name) {
						continue
					}
					for _, p := range s.Params {
						switch p := p.(type) {
						case *syntax.Ident:
							names = append(names, p.Name)
						case *syntax.BinaryExpr:
							names = append(names, p.X.(*syntax.Ident).Name)
						}
					}
				}
			}
		}
		named(t, m, "setting", names)
	}
}

// Every tool and package of a TOOLS = tools(...) declaration is named in its
// module's manual, and so is the file that declares it.
func TestToolsNamed(t *testing.T) {
	for m, files := range modules(t) {
		var names []string
		for _, f := range files {
			for _, s := range parse(t, f).Stmts {
				a, ok := s.(*syntax.AssignStmt)
				if !ok {
					continue
				}
				if id, ok := a.LHS.(*syntax.Ident); !ok || id.Name != "TOOLS" {
					continue
				}
				rel, _ := filepath.Rel(filepath.Join(root, filepath.FromSlash(m)), f)
				names = append(names, filepath.ToSlash(rel))
				syntax.Walk(a.RHS, func(n syntax.Node) bool {
					if l, ok := n.(*syntax.Literal); ok && l.Token == syntax.STRING {
						names = append(names, l.Value.(string))
					}
					return true
				})
			}
		}
		named(t, m, "tool or package", names)
	}
}

// label is a load of a module of the library from Git, at a version.
var label = regexp.MustCompile(`@git//github\.com/dihedron/sidera-module-library:([^@"\s]+)@v\d+\.\d+\.\d+`)

// Every label of the library in the manuals and the READMEs names a file
// that exists.
func TestLabelsPinned(t *testing.T) {
	var docs []string
	for m := range modules(t) {
		docs = append(docs, filepath.Join(root, filepath.FromSlash(m), "manual.adoc"), filepath.Join(root, filepath.FromSlash(m), "README.md"))
	}
	docs = append(docs, filepath.Join(root, "README.md"))
	found := 0
	for _, d := range docs {
		if _, err := os.Stat(d); err != nil {
			continue
		}
		for _, l := range label.FindAllStringSubmatch(read(t, d), -1) {
			found++
			if _, err := os.Stat(filepath.Join(root, filepath.FromSlash(l[1]))); err != nil {
				t.Errorf("%s loads %s, which does not exist", d, l[1])
			}
		}
	}
	if found == 0 {
		t.Error("no manual or README loads a module from Git")
	}
}

// TestExamplesNameTheLibrary checks that a course in a manual that loads the
// library from Git says which versions of it it works with: sidera refuses one
// that does not.
func TestExamplesNameTheLibrary(t *testing.T) {
	block := regexp.MustCompile(`(?ms)^----\n(.*?)\n----$`)
	for dir := range modules(t) {
		name := filepath.Join(root, dir, "manual.adoc")
		for _, m := range block.FindAllStringSubmatch(read(t, name), -1) {
			if strings.Contains(m[1], "@git//") && strings.Contains(m[1], "REQUIRES = ") && !strings.Contains(m[1], "modules = {") {
				t.Errorf("%s: a course loads the library, and its REQUIRES has no modules:\n%s", name, m[1])
			}
		}
	}
}
