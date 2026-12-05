x = 1
# <- @x1
fun f(shadow x):
#            ^ @x2
  y = x + 1
# ^ @y
#     ^ definition -> @x2
  block:
    shadow x = y
#          ^ @x3
#              ^ definition -> @y
    x
#   ^ definition -> @x3
  end
end
f(x)
# ^ @x1-use
# ^ definition -> @x1
x
# <- definition -> @x1
# <- references -> @x1 @x1-use @self
# <- rename newName=z -> @x1 @x1-use @self
