# tk_fixture.py - Ventana Tkinter minima y determinista (familia TkTopLevel) para la bateria de terceros.
# Uso: py -3 tk_fixture.py <x> <y> <geometria.json> [segundos]
# Escribe en <geometria.json> el rectangulo en pantalla y el tipo de medida de cada elemento:
#   text = contraste WCAG del texto · edge = borde del control · mark = marca de la casilla (sin texto propio)
import json, sys, tkinter as tk
from tkinter import ttk

x, y, out = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
life = int(sys.argv[4]) if len(sys.argv) > 4 else 60
root = tk.Tk()
root.title('ZK Fixture Tk')
root.geometry('520x300+%d+%d' % (x, y))
root.resizable(False, False)
items = {
    'texto': (tk.Label(root, text='Texto de prueba ZK', font=('Segoe UI', 14)), 24, 20, 'text'),
    'boton': (tk.Button(root, text='Boton ZK', font=('Segoe UI', 11), width=14), 24, 80, 'edge'),
    'desplegable': (ttk.Combobox(root, values=['Opcion ZK'], font=('Segoe UI', 11), width=16), 24, 140, 'edge'),
    'casilla': (tk.Checkbutton(root), 24, 200, 'mark'),
}
items['desplegable'][0].current(0)
tk.Label(root, text='Casilla ZK', font=('Segoe UI', 11)).place(x=56, y=200)
for w, px, py, _ in items.values():
    w.place(x=px, y=py)

def dump():
    root.update_idletasks()
    data = {'hwnd': int(root.wm_frame(), 16), 'controls': {}}
    for k, (w, _, _, kind) in items.items():
        data['controls'][k] = [w.winfo_rootx(), w.winfo_rooty(), w.winfo_width(), w.winfo_height(), kind]
    with open(out, 'w', encoding='utf-8') as f:
        json.dump(data, f)

root.after(400, dump)
root.after(life * 1000, root.destroy)
root.mainloop()
