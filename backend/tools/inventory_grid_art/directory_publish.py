from time import sleep

def publish_directory(stage, dest):
    # Windows may temporarily keep a handle on a newly generated directory.
    for delay in (0, .05, .1, .2, .4, .8, 1.6):
        if delay:
            sleep(delay)
        if dest.exists() or dest.is_symlink():
            raise FileExistsError(dest)
        try:
            stage.rename(dest)
            return
        except PermissionError as exc:
            if getattr(exc, "winerror", None) not in (5, 32, 33) or delay == 1.6:
                raise
