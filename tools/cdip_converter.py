"""Windows interface for the CD-i Pocket image converter."""

import os
from pathlib import Path
from queue import Empty, SimpleQueue
from threading import Thread
import tkinter as tk
from tkinter import filedialog, messagebox, ttk

from cue_to_cdip import pack_image


WINDOW_TITLE = 'Convertisseur CDIP'
BACKGROUND = '#edf2f4'
INK = '#192b35'
TEAL = '#115f60'


class ConverterWindow:
    def __init__(self, root):
        self.root = root
        self.source = tk.StringVar()
        self.destination = tk.StringVar()
        self.status = tk.StringVar(value='Choisis un fichier CUE pour commencer.')
        self.messages = SimpleQueue()
        self.busy = False
        self.created_file = None

        root.title(WINDOW_TITLE)
        root.configure(background=BACKGROUND)
        root.minsize(620, 350)
        root.protocol('WM_DELETE_WINDOW', self.close)

        style = ttk.Style(root)
        style.theme_use('clam')
        style.configure('TFrame', background=BACKGROUND)
        style.configure('TLabel', background=BACKGROUND, foreground=INK, font=('Segoe UI', 10))
        style.configure('Title.TLabel', font=('Segoe UI', 23, 'bold'))
        style.configure('Field.TLabel', font=('Segoe UI', 10, 'bold'))
        style.configure('TEntry', padding=(8, 6), fieldbackground='white')
        style.configure('TButton', padding=(12, 7), font=('Segoe UI', 10))
        style.configure('Convert.TButton', background=TEAL, foreground='white', bordercolor=TEAL)
        style.map('Convert.TButton', background=[('disabled', '#d1dedf'), ('active', '#0c4b4c')],
                  foreground=[('disabled', '#344b50')])
        style.configure('Horizontal.TProgressbar', background=TEAL, troughcolor='#d9e3e7')

        panel = ttk.Frame(root, padding=(26, 21))
        panel.pack(fill='both', expand=True)
        panel.columnconfigure(0, weight=1)
        ttk.Label(panel, text=WINDOW_TITLE, style='Title.TLabel').grid(row=0, column=0, sticky='w')
        ttk.Label(panel, text='Logiciel indispensable afin de faire fonctionner les jeux CD-i Ready sur la Analogue Pocket.').grid(
            row=1, column=0, columnspan=2, sticky='w', pady=(3, 17))

        field_widgets = []
        fields = (
            ('Fichier CUE', self.source, 'Parcourir…', self.choose_source),
            ('Fichier CDIP à créer', self.destination, 'Choisir…', self.choose_destination),
        )
        for row, (label, variable, action, command) in enumerate(fields):
            position = 2 + row * 2
            ttk.Label(panel, text=label, style='Field.TLabel').grid(row=position, column=0, sticky='w')
            entry = ttk.Entry(panel, textvariable=variable, font=('Segoe UI', 10))
            entry.grid(row=position + 1, column=0, sticky='ew', pady=(5, 11))
            button = ttk.Button(panel, text=action, command=command)
            button.grid(row=position + 1, column=1, sticky='ew', padx=(10, 0), pady=(5, 11))
            field_widgets.extend((entry, button))

        self.progress = ttk.Progressbar(panel, mode='determinate')
        self.progress.grid(row=6, column=0, columnspan=2, sticky='ew', pady=(4, 5))
        status_label = ttk.Label(panel, textvariable=self.status, wraplength=560)
        status_label.grid(row=7, column=0, columnspan=2, sticky='w')
        panel.bind('<Configure>', lambda event: status_label.configure(wraplength=max(200, event.width - 52)))

        actions = ttk.Frame(panel)
        actions.grid(row=8, column=0, columnspan=2, sticky='ew', pady=(16, 0))
        self.open_button = ttk.Button(actions, text='Ouvrir le dossier', command=self.open_folder, state='disabled')
        self.open_button.pack(side='left')
        convert_button = ttk.Button(actions, text='Convertir', command=self.convert, style='Convert.TButton')
        convert_button.pack(side='right')
        self.controls = (*field_widgets, convert_button)
        field_widgets[0].focus_set()

    def choose_source(self):
        selected = filedialog.askopenfilename(parent=self.root, title='Choisir le fichier CUE',
                                              filetypes=[('Fichiers CUE', '*.cue')])
        if selected:
            self.source.set(selected)
            self.destination.set(str(Path(selected).with_suffix('.cdip')))
            self.status.set('Prêt à convertir.')

    def choose_destination(self):
        current = self.destination.get().strip() or self.source.get().strip()
        initial = Path(current)
        initial_name = f'{initial.stem or "Disque"}.cdip'
        selected = filedialog.asksaveasfilename(parent=self.root, title='Enregistrer le fichier CDIP',
                                               initialdir=initial.parent, initialfile=initial_name,
                                               defaultextension='.cdip', filetypes=[('Images CDIP', '*.cdip')],
                                               confirmoverwrite=False)
        if selected:
            self.destination.set(selected)

    def convert(self):
        cue = Path(self.source.get().strip())
        if cue.suffix.lower() != '.cue' or not cue.is_file():
            messagebox.showerror(WINDOW_TITLE, 'Choisis un fichier .cue existant.', parent=self.root)
            return
        destination = self.destination.get().strip()
        output = Path(destination) if destination else cue.with_suffix('.cdip')
        if output.suffix.lower() != '.cdip':
            messagebox.showerror(WINDOW_TITLE, 'Le fichier de sortie doit se terminer par .cdip.', parent=self.root)
            return

        self.destination.set(str(output))
        self.created_file = None
        self.busy = True
        self.progress.configure(value=0)
        self.status.set('Lecture du CUE…')
        self.open_button.state(['disabled'])
        for control in self.controls:
            control.state(['disabled'])
        Thread(target=self.run_conversion, args=(cue, output)).start()
        self.root.after(50, self.poll_conversion)

    def run_conversion(self, cue, output):
        def report(written, total):
            self.messages.put(('progress', written * 100 // total))

        try:
            tracks, _ = pack_image(cue, output, progress=report)
        except FileExistsError:
            self.messages.put(('error', 'Un fichier porte déjà ce nom. Choisis un autre fichier de sortie.'))
        except FileNotFoundError as error:
            self.messages.put(('error', f'Fichier ou dossier introuvable.\n{error.filename}'))
        except Exception as error:
            self.messages.put(('error', str(error)))
        else:
            self.messages.put(('finished', (output, tracks)))

    def poll_conversion(self):
        while True:
            try:
                event, value = self.messages.get_nowait()
            except Empty:
                self.root.after(50, self.poll_conversion)
                return
            if event == 'progress':
                self.progress.configure(value=value)
                self.status.set(f'Conversion en cours · {value} %')
                continue

            self.busy = False
            for control in self.controls:
                control.state(['!disabled'])
            if event == 'finished':
                self.created_file, tracks = value
                track_label = 'piste' if tracks == 1 else 'pistes'
                self.progress.configure(value=100)
                self.status.set(f'{self.created_file.name} créé · {tracks} {track_label}')
                self.open_button.state(['!disabled'])
            else:
                self.progress.configure(value=0)
                self.status.set('Conversion interrompue.')
                messagebox.showerror(WINDOW_TITLE, value, parent=self.root)
            return

    def open_folder(self):
        try:
            os.startfile(self.created_file.resolve().parent)
        except OSError as error:
            messagebox.showerror(WINDOW_TITLE, str(error), parent=self.root)

    def close(self):
        if self.busy:
            messagebox.showinfo(WINDOW_TITLE, 'Attends la fin de la conversion avant de fermer.', parent=self.root)
        else:
            self.root.destroy()


if __name__ == '__main__':
    root = tk.Tk()
    ConverterWindow(root)
    root.mainloop()
