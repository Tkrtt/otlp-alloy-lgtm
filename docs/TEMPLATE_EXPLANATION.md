# Template System and File Watching Explanation

## Overview
This document explains the template system in `pkg/config/template.go` and the file watching mechanism using fsnotify for the alloy-remote-config-server.

## Template System

### Template Loading Process
The template.go file implements a system for:
1. Loading configuration templates from `.conf.tmpl` files
2. Storing them in memory for fast access
3. Dynamically reloading templates when files change

### Core Components

#### Template Storage
```go
var (
    templates              = make(map[string]*template.Template)
    globalStorage *Storage = nil
    configFolder           = "conf"
)
```
- `templates` is a map that stores compiled Go templates indexed by their name (filename without `.conf.tmpl` extension)
- `configFolder` is the default configuration directory set to "conf"

#### LoadTemplates Function
```go
func LoadTemplates(path string) error
```
This function:
1. Finds all `.conf.tmpl` files in the specified directory using `filepath.Glob`
2. Reads each template file content using `ioutil.ReadFile`
3. Parses the content as a Go template using `html/template`
4. Stores the template in the `templates` map with the key being the filename without the `.conf.tmpl` extension

Example: `hantang.conf.tmpl` becomes available in the templates map with key "hantang"

### Template Usage in API
Templates are used in the gRPC service in the `GetConfig` method:
```go
func (ImplementedCollectorServiceHandler) GetConfig(
    ctx context.Context,
    req *connect.Request[v1.GetConfigRequest],
) 
```

The process:
1. Client requests a config with an ID and optional attributes
2. Client can specify which template to use via the "template" attribute (defaults to "default")
3. Template is retrieved from the `templates` map
4. Template is executed with metadata (ID and attributes) to generate the final configuration
5. Result is stored in the storage system for later retrieval

## File System Watching with fsnotify

### StartTemplateWatcher Function
```go
func StartTemplateWatcher(path string)
```

This function implements real-time file watching using the `fsnotify` library:

#### Key Features:
1. **Creates a file watcher**: `fsnotify.NewWatcher()` creates an OS-level file system watcher
2. **Watches directory**: Adds the specified config folder to the watcher
3. **Event handling**: Listens for file system events (Create, Write, Remove, Rename, Chmod)
4. **Selective reloading**: Only reloads templates when `.conf.tmpl` files change

#### Event Filtering:
```go
if event.Op&fsnotify.Create == fsnotify.Create ||
   event.Op&fsnotify.Write == fsnotify.Write ||
   event.Op&fsnotify.Remove == fsnotify.Remove
```
- Only responds to Create (new file), Write (file modified), and Remove (file deleted) events
- Ignores Rename and Chmod events to avoid unnecessary reloads

#### File Type Filtering:
```go
if strings.HasSuffix(event.Name, ".conf.tmpl")
```
- Only reloads templates if the changed file ends with `.conf.tmpl`
- Prevents unnecessary reloads when other files in the directory change

### How fsnotify Works (Polling Mechanism)

The fsnotify library works differently depending on the operating system:

#### Linux:
- Uses `inotify` system calls
- No polling - it's an event-driven system where the kernel notifies the application of changes
- Very efficient with minimal CPU and I/O overhead

#### macOS:
- Uses `FSEvents` or `kqueue` depending on configuration
- Either event-driven (kqueue) or kernel-based notifications (FSEvents)
- Very efficient, no polling

#### Windows:
- Uses `ReadDirectoryChangesW` API
- Event-driven, no polling required
- Efficient file watching

### Alternative Polling Mechanism
```go
func StartTemplateWatcherWithInterval(path string, interval time.Duration)
```

This function provides an alternative to fsnotify-based watching:
- Uses a ticker to periodically reload all templates at the specified interval
- This is actual polling - it checks for changes at regular intervals
- Less efficient than fsnotify but serves as a fallback option
- Not currently used in the main application

## Template Example
From `hantang.conf.tmpl`:
```go
// this is a comment: {{ .Id }}
prometheus.exporter.unix "default" {
}

loki.echo "hello" {
}
```

From `alloy-main-proxy.conf.tmpl`:
```go
// Template for main proxy configuration
// ID: {{.Id}}
// Attributes: {{range $key, $value := .Attributes}}{{$key}}={{$value}} {{end}}

server "main-proxy" {
  {{if index .Attributes "port"}}
  listen_addr = "{{index .Attributes "port"}}"
  {{else}}
  listen_addr = "0.0.0.0:8080"
  {{end}}
}
```

Templates support:
- Variables: `{{ .Id }}` - the collector ID
- Attributes: `{{ .Attributes "key" }}` - client-provided attributes
- Conditionals: `{{if ...}} ... {{else}} ... {{end}}`
- Ranges: `{{range $key, $value := .Attributes}} ... {{end}}`

## Application Flow
1. Server starts in `pkg/config/server.go`
2. Templates are initially loaded from the config folder
3. Template watcher is started in a goroutine
4. When a client requests a config:
   - The appropriate template is retrieved from the `templates` map
   - The template is executed with the client's metadata (ID and attributes)
   - The result is stored in the global storage
5. When template files change on disk:
   - fsnotify detects the change
   - All templates are reloaded to reflect the changes
   - Future requests will use the updated templates

## Performance Considerations
- fsnotify provides efficient, event-driven file watching with minimal overhead
- Templates are pre-compiled and stored in memory for fast execution
- Changes to templates are immediately reflected without server restart
- The system handles multiple concurrent clients efficiently