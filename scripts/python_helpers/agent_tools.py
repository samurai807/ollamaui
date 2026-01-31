"""
Agent Tools - Python helper library for Ollama UI Agent Mode

This module provides utility functions that can be used in run_python calls
to perform common operations like file I/O, web requests, shell commands, etc.

All functions are designed to work within the Docker container workspace.
"""

import os
import json
import subprocess
import urllib.request
import urllib.error
from pathlib import Path
from typing import Optional, List, Dict, Any, Union
from datetime import datetime

# Workspace root (mounted from host)
WORKSPACE_ROOT = Path("/workspace")


# =============================================================================
# FILE OPERATIONS
# =============================================================================

def write_file(path: str, content: str, encoding: str = "utf-8") -> Dict[str, Any]:
    """
    Create or overwrite a file with the given content.

    Args:
        path: File path relative to workspace root, or absolute path
        content: Content to write to the file
        encoding: File encoding (default: utf-8)

    Returns:
        Dict with 'success', 'path', and 'bytes_written' keys

    Example:
        write_file("myproject/main.py", "print('hello')")
        write_file("notes.txt", "Some notes here")
    """
    file_path = _resolve_path(path)
    file_path.parent.mkdir(parents=True, exist_ok=True)

    file_path.write_text(content, encoding=encoding)

    return {
        "success": True,
        "path": str(file_path),
        "bytes_written": len(content.encode(encoding))
    }


def read_file(path: str, encoding: str = "utf-8") -> str:
    """
    Read the contents of a file.

    Args:
        path: File path relative to workspace root, or absolute path
        encoding: File encoding (default: utf-8)

    Returns:
        File contents as string

    Example:
        content = read_file("config.json")
        data = json.loads(read_file("data.json"))
    """
    file_path = _resolve_path(path)
    return file_path.read_text(encoding=encoding)


def append_file(path: str, content: str, encoding: str = "utf-8") -> Dict[str, Any]:
    """
    Append content to an existing file (creates if doesn't exist).

    Args:
        path: File path relative to workspace root
        content: Content to append
        encoding: File encoding (default: utf-8)

    Returns:
        Dict with 'success', 'path', and 'bytes_written' keys
    """
    file_path = _resolve_path(path)
    file_path.parent.mkdir(parents=True, exist_ok=True)

    with open(file_path, "a", encoding=encoding) as f:
        f.write(content)

    return {
        "success": True,
        "path": str(file_path),
        "bytes_written": len(content.encode(encoding))
    }


def delete_file(path: str) -> Dict[str, Any]:
    """
    Delete a file.

    Args:
        path: File path relative to workspace root

    Returns:
        Dict with 'success' and 'path' keys
    """
    file_path = _resolve_path(path)
    if file_path.exists():
        file_path.unlink()
        return {"success": True, "path": str(file_path)}
    return {"success": False, "error": f"File not found: {path}"}


def file_exists(path: str) -> bool:
    """Check if a file exists."""
    return _resolve_path(path).exists()


def list_files(path: str = ".", pattern: str = "*", recursive: bool = False) -> List[str]:
    """
    List files in a directory.

    Args:
        path: Directory path relative to workspace root
        pattern: Glob pattern to filter files (default: "*")
        recursive: If True, search recursively (default: False)

    Returns:
        List of file paths (relative to workspace root)

    Example:
        list_files(".")  # List all files in workspace
        list_files("src", "*.py", recursive=True)  # All Python files in src/
    """
    dir_path = _resolve_path(path)
    if not dir_path.is_dir():
        return []

    if recursive:
        files = list(dir_path.rglob(pattern))
    else:
        files = list(dir_path.glob(pattern))

    return [str(f.relative_to(WORKSPACE_ROOT)) for f in files if f.is_file()]


def list_dirs(path: str = ".") -> List[str]:
    """
    List subdirectories in a directory.

    Args:
        path: Directory path relative to workspace root

    Returns:
        List of directory names
    """
    dir_path = _resolve_path(path)
    if not dir_path.is_dir():
        return []

    return [d.name for d in dir_path.iterdir() if d.is_dir()]


def mkdir(path: str) -> Dict[str, Any]:
    """
    Create a directory (and parent directories if needed).

    Args:
        path: Directory path relative to workspace root

    Returns:
        Dict with 'success' and 'path' keys
    """
    dir_path = _resolve_path(path)
    dir_path.mkdir(parents=True, exist_ok=True)
    return {"success": True, "path": str(dir_path)}


def tree(path: str = ".", max_depth: int = 3) -> str:
    """
    Generate a tree view of directory structure.

    Args:
        path: Directory path relative to workspace root
        max_depth: Maximum depth to traverse (default: 3)

    Returns:
        String representation of directory tree
    """
    dir_path = _resolve_path(path)
    lines = []
    _build_tree(dir_path, lines, "", max_depth, 0)
    return "\n".join(lines)


# =============================================================================
# WEB OPERATIONS
# =============================================================================

def fetch_url(url: str, headers: Optional[Dict[str, str]] = None,
              timeout: int = 30) -> Dict[str, Any]:
    """
    Fetch content from a URL.

    Args:
        url: URL to fetch
        headers: Optional HTTP headers
        timeout: Request timeout in seconds (default: 30)

    Returns:
        Dict with 'success', 'status_code', 'content', 'headers' keys

    Example:
        result = fetch_url("https://api.github.com/users/octocat")
        data = json.loads(result['content'])
    """
    try:
        req = urllib.request.Request(url)
        req.add_header("User-Agent", "OllamaUI-Agent/1.0")

        if headers:
            for key, value in headers.items():
                req.add_header(key, value)

        with urllib.request.urlopen(req, timeout=timeout) as response:
            content = response.read().decode("utf-8", errors="replace")
            return {
                "success": True,
                "status_code": response.status,
                "content": content,
                "headers": dict(response.headers),
                "url": response.url
            }
    except urllib.error.HTTPError as e:
        return {
            "success": False,
            "status_code": e.code,
            "error": str(e),
            "content": e.read().decode("utf-8", errors="replace") if e.fp else ""
        }
    except Exception as e:
        return {
            "success": False,
            "error": str(e)
        }


def download_file(url: str, save_path: str, timeout: int = 60) -> Dict[str, Any]:
    """
    Download a file from URL and save to workspace.

    Args:
        url: URL to download from
        save_path: Path to save file (relative to workspace)
        timeout: Request timeout in seconds

    Returns:
        Dict with 'success', 'path', 'bytes_downloaded' keys
    """
    try:
        file_path = _resolve_path(save_path)
        file_path.parent.mkdir(parents=True, exist_ok=True)

        req = urllib.request.Request(url)
        req.add_header("User-Agent", "OllamaUI-Agent/1.0")

        with urllib.request.urlopen(req, timeout=timeout) as response:
            content = response.read()
            file_path.write_bytes(content)

            return {
                "success": True,
                "path": str(file_path),
                "bytes_downloaded": len(content)
            }
    except Exception as e:
        return {
            "success": False,
            "error": str(e)
        }


# =============================================================================
# SHELL OPERATIONS
# =============================================================================

def run_shell(command: str, cwd: Optional[str] = None,
              timeout: int = 60) -> Dict[str, Any]:
    """
    Run a shell command in the container.

    Args:
        command: Shell command to execute
        cwd: Working directory (relative to workspace, default: workspace root)
        timeout: Command timeout in seconds (default: 60)

    Returns:
        Dict with 'success', 'exit_code', 'stdout', 'stderr' keys

    Example:
        run_shell("pip install requests")
        run_shell("ls -la", cwd="myproject")
        run_shell("python script.py", cwd="src")
    """
    work_dir = _resolve_path(cwd) if cwd else WORKSPACE_ROOT

    try:
        result = subprocess.run(
            command,
            shell=True,
            cwd=str(work_dir),
            capture_output=True,
            text=True,
            timeout=timeout
        )

        return {
            "success": result.returncode == 0,
            "exit_code": result.returncode,
            "stdout": result.stdout,
            "stderr": result.stderr
        }
    except subprocess.TimeoutExpired:
        return {
            "success": False,
            "error": f"Command timed out after {timeout} seconds"
        }
    except Exception as e:
        return {
            "success": False,
            "error": str(e)
        }


def pip_install(*packages: str) -> Dict[str, Any]:
    """
    Install Python packages using pip.

    Args:
        *packages: Package names to install

    Returns:
        Dict with installation result

    Example:
        pip_install("requests", "beautifulsoup4")
        pip_install("pandas>=2.0")
    """
    if not packages:
        return {"success": False, "error": "No packages specified"}

    cmd = f"pip install {' '.join(packages)}"
    return run_shell(cmd)


# =============================================================================
# JSON/DATA OPERATIONS
# =============================================================================

def read_json(path: str) -> Any:
    """
    Read and parse a JSON file.

    Args:
        path: File path relative to workspace root

    Returns:
        Parsed JSON data (dict, list, etc.)
    """
    content = read_file(path)
    return json.loads(content)


def write_json(path: str, data: Any, indent: int = 2) -> Dict[str, Any]:
    """
    Write data to a JSON file.

    Args:
        path: File path relative to workspace root
        data: Data to serialize to JSON
        indent: JSON indentation (default: 2)

    Returns:
        Dict with write result
    """
    content = json.dumps(data, indent=indent, ensure_ascii=False)
    return write_file(path, content)


# =============================================================================
# UTILITY FUNCTIONS
# =============================================================================

def get_workspace_path() -> str:
    """Get the absolute path to the workspace root."""
    return str(WORKSPACE_ROOT)


def log(message: str, level: str = "INFO") -> None:
    """
    Print a log message with timestamp.

    Args:
        message: Message to log
        level: Log level (INFO, WARNING, ERROR, DEBUG)
    """
    timestamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    print(f"[{timestamp}] [{level}] {message}")


def save_artifact(name: str, content: Union[str, bytes, dict]) -> Dict[str, Any]:
    """
    Save an artifact to the artifacts directory.

    Args:
        name: Artifact filename
        content: Content to save (string, bytes, or dict for JSON)

    Returns:
        Dict with save result
    """
    artifacts_dir = WORKSPACE_ROOT / "artifacts"
    artifacts_dir.mkdir(exist_ok=True)

    file_path = artifacts_dir / name

    if isinstance(content, dict):
        file_path.write_text(json.dumps(content, indent=2))
    elif isinstance(content, bytes):
        file_path.write_bytes(content)
    else:
        file_path.write_text(str(content))

    return {
        "success": True,
        "path": str(file_path),
        "artifact_name": name
    }


# =============================================================================
# INTERNAL HELPERS
# =============================================================================

def _resolve_path(path: Optional[str]) -> Path:
    """Resolve a path relative to workspace root."""
    if path is None:
        return WORKSPACE_ROOT

    p = Path(path)
    if p.is_absolute():
        return p
    return WORKSPACE_ROOT / p


def _build_tree(path: Path, lines: List[str], prefix: str,
                max_depth: int, current_depth: int) -> None:
    """Build tree structure recursively."""
    if current_depth > max_depth:
        return

    if current_depth == 0:
        lines.append(str(path.name or path))

    entries = sorted(path.iterdir(), key=lambda e: (not e.is_dir(), e.name.lower()))

    for i, entry in enumerate(entries):
        is_last = i == len(entries) - 1
        connector = "└── " if is_last else "├── "
        lines.append(f"{prefix}{connector}{entry.name}")

        if entry.is_dir() and current_depth < max_depth:
            extension = "    " if is_last else "│   "
            _build_tree(entry, lines, prefix + extension, max_depth, current_depth + 1)


# =============================================================================
# CONVENIENCE EXPORTS
# =============================================================================

__all__ = [
    # File operations
    "write_file", "read_file", "append_file", "delete_file",
    "file_exists", "list_files", "list_dirs", "mkdir", "tree",
    # Web operations
    "fetch_url", "download_file",
    # Shell operations
    "run_shell", "pip_install",
    # JSON operations
    "read_json", "write_json",
    # Utilities
    "get_workspace_path", "log", "save_artifact",
    # Constants
    "WORKSPACE_ROOT"
]


if __name__ == "__main__":
    # Quick test
    print("Agent Tools loaded successfully!")
    print(f"Workspace root: {WORKSPACE_ROOT}")
    print(f"Available functions: {', '.join(__all__)}")
