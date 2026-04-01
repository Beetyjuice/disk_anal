import os
import json
from flask import Flask, render_template, jsonify
from pathlib import Path

app = Flask(__name__)

# CONFIGURATION: Change this to the folder you want to analyze
# Default is your Home directory
TARGET_PATH = os.path.expanduser("~") 

def get_size(path):
    """Recursively calculate total size of a path"""
    total_size = 0
    try:
        if os.path.isfile(path):
            return os.path.getsize(path)
        for entry in os.scandir(path):
            if entry.is_file():
                total_size += entry.stat().st_size
            elif entry.is_dir():
                total_size += get_size(entry.path)
    except PermissionError:
        pass # Skip folders we don't have permission to read
    return total_size

def format_size(size_bytes):
    """Convert bytes to human readable format"""
    for unit in ['B', 'KB', 'MB', 'GB', 'TB']:
        if size_bytes < 1024.0:
            return f"{size_bytes:.2f} {unit}"
        size_bytes /= 1024.0
    return f"{size_bytes:.2f} PB"

@app.route('/')
def index():
    return render_template('index.html')

@app.route('/api/scan')
def scan_directory():
    """API endpoint to return file data"""
    data = []
    try:
        # We only scan the immediate children of TARGET_PATH for the main view
        # to avoid crashing the browser with millions of files at once.
        for entry in os.scandir(TARGET_PATH):
            if entry.name.startswith('.'): continue # Skip hidden files
            
            size = get_size(entry.path)
            is_dir = entry.is_dir()
            
            data.append({
                'name': entry.name,
                'size': size,
                'size_human': format_size(size),
                'type': 'folder' if is_dir else 'file',
                'path': entry.path
            })
            
        # Sort by size (largest first)
        data.sort(key=lambda x: x['size'], reverse=True)
        
        return jsonify({
            'status': 'success',
            'path': TARGET_PATH,
            'data': data
        })
    except Exception as e:
        return jsonify({'status': 'error', 'message': str(e)}), 500

if __name__ == '__main__':
    print(f"Starting DiskDive on http://127.0.0.1:5000")
    print(f"Scanning directory: {TARGET_PATH}")
    app.run(debug=True, port=5000)
