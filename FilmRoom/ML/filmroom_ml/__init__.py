"""Training and offline tools for Film Room's player tracking.

The iPad app does detection, tracking and number reading on device. This
package makes the models it uses and the datasets they learn from:

- ``prelabel``: pull frames from drone clips and pre-draw player boxes,
  for fixing in a labeling tool.
- ``train_detector`` / ``export_detector``: fine-tune RF-DETR on those
  frames and export the Core ML model the app loads.
- ``track_clip``: track players through clips and save torso crops per
  track, so labeling one number labels every crop of that player.
- ``jersey``: train the jersey number classifier on those crops and export
  it for the app.
"""
