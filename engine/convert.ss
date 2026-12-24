;; Turns runs of bytecode into calls of numbered C procedures, as Chez's own s/bootpbchunk.ss does. Run in build/ios.

;; A number takes 16 bits of an instruction. Chez stops by itself past them, in the middle of the work; this leaves
;; room to see it coming.
(define numbers 65536)
(define most 62000)

(define next 0)
(define registrations '())

(define (file-bytes file) (call-with-port (open-file-input-port file) get-bytevector-all))
(define (write-bytes! file bytes)
  (call-with-port (open-file-output-port file (file-options no-fail)) (lambda (port) (put-bytevector port bytes))))

;; Tuna uses an object only while its first line is the hash of the text it was compiled from.
(define (first-line bytes)
  (let loop ([i 0])
    (if (fx= (bytevector-u8-ref bytes i) 10)
        (let ([line (make-bytevector i)]) (bytevector-copy! bytes 0 line 0 i) line)
        (loop (fx+ i 1)))))

;; Several C files for a large object, so that they compile side by side.
(define (convert-bytes bytes)
  (write-bytes! "work/in" bytes)
  (let* ([names (map (lambda (i) (format "tuna_converted_~a_~a" (length registrations) i))
                     (iota (+ 1 (quotient (bytevector-length bytes) 125000))))]
         [start next])
    (set! next
      (pbchunk-convert-file "work/in" "work/out" (map (lambda (name) (format "converted/~a.c" name)) names) names start))
    (when (> next most)
      (errorf 'convert "~a of ~a numbers for converted code are used, more than ~a" next numbers most))
    (set! registrations (append names registrations))
    (file-bytes "work/out")))

(define (convert-object! file)
  (let* ([bytes (file-bytes file)] [converted (convert-bytes bytes)])
    (unless (bytevector=? (first-line bytes) (first-line converted))
      (errorf 'convert "~a no longer says which text it was made from" file))
    (write-bytes! file converted)))

(define (convert! in out) (write-bytes! out (convert-bytes (file-bytes in))))

(define (run command) (unless (zero? (system command)) (errorf 'convert "failed: ~a" command)))

;; start and the plugin manager are inside Tuna's boot file, so they are converted before it is made.
(let ([carried "work/kernel/build/boot/carried"])
  (let ([objects (map convert-bytes (call-with-port (open-file-input-port carried) fasl-read))])
    (call-with-port (open-file-output-port carried (file-options no-fail)) (lambda (port) (fasl-write objects port)))))
(let ([chez (getenv "CHEZ_DIR")])
  (run (format "cd work/kernel && '~a' -q --script boot/make-boot.ss '~a'" (getenv "SCHEME") chez))
  (convert! "work/kernel/build/boot/fasl/tuna.boot" "work/tuna.boot")
  (convert! (string-append chez "/petite.boot") "work/petite.boot")
  (convert! (string-append chez "/scheme.boot") "work/scheme.boot"))
(vfasl-convert-file "work/petite.boot" "boot/petite.boot" '())
(vfasl-convert-file "work/scheme.boot" "boot/scheme.boot" '("petite"))
(vfasl-convert-file "work/tuna.boot" "boot/tuna.boot" '("scheme" "petite"))
(printf "Chez and Tuna: ~a numbers\n" next)

(call-with-input-file "work/objects"
  (lambda (port)
    (let loop ()
      (let ([file (read port)])
        (unless (eof-object? file)
          (convert-object! (string-append "engine/" file))
          (loop))))))

;; The highest numbers first, since Chez's table grows to the highest it has seen.
(call-with-output-file "converted/register.c"
  (lambda (port)
    (for-each (lambda (name) (fprintf port "void ~a(void);\n" name)) registrations)
    (fprintf port "void tuna_register_converted(void) {\n")
    (for-each (lambda (name) (fprintf port "  ~a();\n" name)) registrations)
    (fprintf port "}\n")))
(printf "converted code: ~a of ~a numbers used\n" next numbers)
