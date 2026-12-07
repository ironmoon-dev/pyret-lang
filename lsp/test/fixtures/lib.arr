provide: double, data Shape end
#                     ^^^^^ @Shape-provide
data Shape:
#    ^^^^^ rename newName=Figure -> @self @Shape-provide
  | circle(r :: Number)
end
fun double(n): n * 2 end
