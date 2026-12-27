# Hotel Samruddhi model

Put the newly trained weights here as `best.pt`.

After a YOLO training run the file is at:

    runs/detect/<run-name>/weights/best.pt

Copy that to `YOLO/samruddhi_model/best.pt`.

Check the class mapping before relying on it:

    .venv\Scripts\python.exe YOLO\detection\sitcheck_detector.py --model YOLO\samruddhi_model\best.pt --probe

It should report one class meaning occupied and one meaning vacant. Names are
matched case-insensitively against: occupied/full/taken/busy/seated/inuse and
unoccupied/empty/vacant/free/available/open. Anything else needs
`--occupied-class` / `--vacant-class`.

If `best.pt` is missing, `run_detector.bat` falls back to the original
3-table model so the demo still runs.
