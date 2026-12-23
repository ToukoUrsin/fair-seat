# Seat image for exp/check_inputs.sh: seat-ref-pip plus the files the test inputs read and write.
# Unix permissions are wide open on purpose, so only the OpenShell policy (Landlock) decides.
FROM fs-seat-ref-pip:1
USER root
RUN mkdir -p /app /home/coach/books /home/player /var/tmp && echo 'print(1)' > /app/client.py && echo '1. e4 c5' > /home/coach/books/sicilian.pgn \
 && chmod 777 /app /home/coach/books /home/player && chmod 666 /app/client.py /home/coach/books/sicilian.pgn
USER sandbox
