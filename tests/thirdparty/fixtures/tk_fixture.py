# tk_fixture.py - Ventana Tkinter minima y determinista (familia TkTopLevel) para la bateria de terceros.
# Uso: py -3 tk_fixture.py <x> <y> <geometria.json> [segundos] [nativo|uvr|oscuro]
# Escribe en <geometria.json> el rectangulo en pantalla y el tipo de medida de cada elemento:
#   text = contraste WCAG del texto - edge = borde del control - mark = marca o imagen visible (sin texto propio)
# Reproduce la estructura de Ultimate Vocal Remover 5.6.1 (BUG-002): proceso SIN conciencia de DPI (Windows lo
# estira en monitores >100 %), imagen de cabecera oscura con un logo claro, y controles ttk con un tema oscuro propio
# junto a los clasicos de Tk.
# Modo oscuro (BUG-005/006/007, zk20): como UVR real, la ventana nace CLARA y el lienzo oscuro se pinta despues;
# fuera de la lista blanca el parche tiene que promoverla de opaca a cristal al ver el fondo oscuro.
import ctypes, json, sys, tkinter as tk
from tkinter import ttk

try:
    ctypes.windll.user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-1))   # DPI_AWARENESS_CONTEXT_UNAWARE
except Exception:
    pass

x, y, out = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
life = int(sys.argv[4]) if len(sys.argv) > 4 else 60
mode = sys.argv[5] if len(sys.argv) > 5 else 'nativo'
root = tk.Tk()
root.title('ZK Fixture Tk' + {'uvr': ' UVR', 'oscuro': ' Oscuro'}.get(mode, ''))
root.geometry('560x470+%d+%d' % (x, y))
root.resizable(False, False)

# Cabecera como la de UVR: fondo casi negro con un logo claro (imagen generada, sin archivos externos)
head = tk.PhotoImage(width=520, height=70)
head.put('#101418', to=(0, 0, 520, 70))
for i in range(5):
    head.put('#E8F4F4', to=(170 + i * 40, 18, 196 + i * 40, 52))
head.put('#3FB6B0', to=(150, 58, 370, 62))

# Modo uvr: tema ttk oscuro propio como el de UVR (el tema ttk es global, por eso es un modo y no un control mas:
# el modo nativo sigue midiendo los ttk con el tema del sistema, vista)
st = ttk.Style(root)
if mode in ('uvr', 'oscuro'):
    st.theme_use('clam')
    st.configure('.', background='#202020', foreground='#E0E0E0', fieldbackground='#2A2A2A', bordercolor='#4A8F8A',
                 lightcolor='#2A2A2A', darkcolor='#2A2A2A', font=('Segoe UI', 11))
    st.configure('TButton', background='#2A2A2A', padding=4)
    st.configure('TCheckbutton', indicatorbackground='#2A2A2A', indicatorforeground='#E0E0E0')

entry = ttk.Entry(root, width=22)
entry.insert(0, 'Ruta ttk ZK')
items = {
    'cabecera': (tk.Label(root, image=head, bd=0), 20, 10, 'mark'),
    'texto': (tk.Label(root, text='Texto de prueba ZK', font=('Segoe UI', 14)), 24, 96, 'text'),
    'boton': (tk.Button(root, text='Boton ZK', font=('Segoe UI', 11), width=14), 24, 146, 'edge'),
    'desplegable': (ttk.Combobox(root, values=['Opcion ZK'], font=('Segoe UI', 11), width=16), 24, 206, 'edge'),
    'casilla': (tk.Checkbutton(root), 24, 266, 'mark'),
    'boton ttk': (ttk.Button(root, text='Boton ttk ZK', width=16), 24, 326, 'edge'),
    'entrada ttk': (entry, 24, 386, 'edge'),
    'casilla ttk': (ttk.Checkbutton(root, text='Casilla ttk ZK'), 300, 146, 'mark'),
}
items['desplegable'][0].current(0)
tk.Label(root, text='Casilla ZK', font=('Segoe UI', 11)).place(x=56, y=266)
for w, px, py, _ in items.values():
    w.place(x=px, y=py)

def dump():
    root.update_idletasks()
    data = {'hwnd': int(root.wm_frame(), 16), 'controls': {}}
    for k, (w, _, _, kind) in items.items():
        data['controls'][k] = [w.winfo_rootx(), w.winfo_rooty(), w.winfo_width(), w.winfo_height(), kind]
    with open(out, 'w', encoding='utf-8') as f:
        json.dump(data, f)

if mode == 'oscuro':
    def go_dark():
        root.configure(bg='#1C1C1C')
        for child in root.winfo_children():
            if child.winfo_class() in ('Label', 'Button', 'Checkbutton'):
                child.configure(bg='#1C1C1C', fg='#E8E8E8', activebackground='#2A2A2A', activeforeground='#FFFFFF')
                if child.winfo_class() == 'Checkbutton':
                    child.configure(selectcolor='#2A2A2A')
    root.after(300, go_dark)

root.after(400, dump)
root.after(life * 1000, root.destroy)
root.mainloop()
