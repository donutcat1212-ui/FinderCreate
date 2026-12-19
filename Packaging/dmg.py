from pathlib import Path

app = Path(defines["app"]).resolve()
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources/FinderCreate.icns")
background = str(Path("Packaging/Install.png").resolve())
format = "UDZO"
window_rect = ((220, 170), (640, 368))
icon_locations = {app.name: (157, 167), "Applications": (483, 167)}
icon_size = 112
text_size = 14
show_toolbar = False
show_status_bar = False
show_sidebar = False
show_pathbar = False
