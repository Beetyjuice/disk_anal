import os
import json
from flask import Flask, render_template, jsonify, request
from pathlib import Path
from datetime import datetime

app = Flask(__name__)

# CONFIGURATION: Starting directory
START_PATH = os.path.expanduser("~")

def get_file_extension(filename):
    """Get file extension"""
    if os.path.isfile(filename):
        return os.path.splitext(filename)[1].lower() or 'no extension'
    return 'folder'

def get_file_dates(path):
    """Get creation and modification dates"""
    try:
        stat = os.stat(path)
        modified = datetime.fromtimestamp(stat.st_mtime).strftime('%Y-%m-%d %H:%M:%S')
        created = datetime.fromtimestamp(stat.st_ctime).strftime('%Y-%m-%d %H:%M:%S')
        accessed = datetime.fromtimestamp(stat.st_atime).strftime('%Y-%m-%d %H:%M:%S')
        return {
            'modified': modified,
            'created': created,
            'accessed': accessed
        }
    except:
        return {'modified': 'N/A', 'created': 'N/A', 'accessed': 'N/A'}

def get_size(path):
    """Calculate size of file or folder"""
    try:
        if os.path.isfile(path):
            return os.path.getsize(path)
        total_size = 0
        for entry in os.scandir(path):
            try:
                if entry.is_file():
                    total_size += entry.stat().st_size
                elif entry.is_dir():
                    total_size += get_size(entry.path)
            except (PermissionError, OSError):
                continue
        return total_size
    except (PermissionError, OSError):
        return 0

def format_size(size_bytes):
    """Convert bytes to human readable format"""
    for unit in ['B', 'KB', 'MB', 'GB', 'TB']:
        if size_bytes < 1024.0:
            return f"{size_bytes:.2f} {unit}"
        size_bytes /= 1024.0
    return f"{size_bytes:.2f} PB"

def get_parent_path(current_path):
    """Get parent directory path"""
    return os.path.dirname(current_path)

@app.route('/')
def index():
    return render_template('index.html', start_path=START_PATH)

@app.route('/api/scan')
def scan_directory():
    """API endpoint to return file data with navigation support"""
    path = request.args.get('path', START_PATH)
    
    # Security: Prevent directory traversal attacks
    try:
        real_path = os.path.realpath(path)
        # Optionally restrict to certain base directories
        # if not real_path.startswith(os.path.realpath(START_PATH)):
        #     return jsonify({'status': 'error', 'message': 'Access denied'}), 403
    except:
        return jsonify({'status': 'error', 'message': 'Invalid path'}), 400
    
    if not os.path.exists(real_path):
        return jsonify({'status': 'error', 'message': 'Path does not exist'}), 404
    
    data = []
    try:
        for entry in os.scandir(real_path):
            try:
                if entry.name.startswith('.') and entry.name not in ['..', '.']:
                    continue  # Skip hidden files
                
                is_dir = entry.is_dir()
                size = get_size(entry.path) if is_dir else entry.stat().st_size
                dates = get_file_dates(entry.path)
                extension = get_file_extension(entry.path)
                
                data.append({
                    'name': entry.name,
                    'size': size,
                    'size_human': format_size(size),
                    'type': 'folder' if is_dir else 'file',
                    'path': entry.path,
                    'extension': extension,
                    'modified': dates['modified'],
                    'created': dates['created'],
                    'accessed': dates['accessed'],
                    'is_dir': is_dir
                })
            except (PermissionError, OSError) as e:
                continue
        
        # Sort by size (largest first)
        data.sort(key=lambda x: x['size'], reverse=True)
        
        # Get breadcrumb navigation
        breadcrumbs = []
        current = real_path
        while current and current != os.path.dirname(current):
            breadcrumbs.append({'name': os.path.basename(current) or current, 'path': current})
            current = os.path.dirname(current)
        breadcrumbs.reverse()
        
        parent_path = get_parent_path(real_path) if real_path != START_PATH else None
        
        return jsonify({
            'status': 'success',
            'current_path': real_path,
            'parent_path': parent_path,
            'breadcrumbs': breadcrumbs,
            'data': data,
            'total_items': len(data),
            'total_size': sum(item['size'] for item in data),
            'total_size_human': format_size(sum(item['size'] for item in data))
        })
        
    except Exception as e:
        return jsonify({'status': 'error', 'message': str(e)}), 500

@app.route('/api/file-info')
def file_info():
    """Get detailed info about a specific file"""
    path = request.args.get('path', '')
    
    try:
        if not os.path.exists(path):
            return jsonify({'status': 'error', 'message': 'File not found'}), 404
        
        stat = os.stat(path)
        is_dir = os.path.isdir(path)
        
        info = {
            'name': os.path.basename(path),
            'path': path,
            'type': 'folder' if is_dir else 'file',
            'size': stat.st_size if not is_dir else get_size(path),
            'size_human': format_size(stat.st_size if not is_dir else get_size(path)),
            'extension': get_file_extension(path),
            'modified': datetime.fromtimestamp(stat.st_mtime).strftime('%Y-%m-%d %H:%M:%S'),
            'created': datetime.fromtimestamp(stat.st_ctime).strftime('%Y-%m-%d %H:%M:%S'),
            'accessed': datetime.fromtimestamp(stat.st_atime).strftime('%Y-%m-%d %H:%M:%S'),
            'permissions': oct(stat.st_mode)[-3:],
            'inode': stat.st_ino,
            'is_dir': is_dir
        }
        
        return jsonify({'status': 'success', 'info': info})
        
    except Exception as e:
        return jsonify({'status': 'error', 'message': str(e)}), 500

if __name__ == '__main__':
    print(f"🚀 Starting Enhanced Disk Analyzer")
    print(f"📁 Scanning directory: {START_PATH}")
    print(f"🌐 Open http://127.0.0.1:5000 in your browser")
    app.run(debug=True, port=5000, threaded=True)
