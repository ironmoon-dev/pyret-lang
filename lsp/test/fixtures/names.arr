data Shape:
#    ^^^^^ @Shape
# <- diagnostic -> nothing
  | circle(radius :: Number)
#   ^^^^^^ @circle
#          ^^^^^^ references -> @self
#                    ^^^^^^ rename newName=Num -> refused
  | square(side :: Number)
#   ^^^^^^ @square
end

area :: (Shape -> Number)
# <- @area-contract
# <- definition -> @area-contract @area-fun
#        ^^^^^ @Shape-use
#        ^^^^^ definition -> @Shape
fun area(s):
#   ^^^^ @area-fun
#   ^^^^ definition -> @area-contract @area-fun
#        ^ @s
  cases(Shape) s:
#       ^^^^^ references -> @Shape @Shape-use @self
#              ^ definition -> @s
    | circle(r) => 3 * r * r
#            ^ @r
#                      ^ @r-use
#                      ^ definition -> @r
#                          ^ references -> @r @r-use @self
    | square(w) => w * w
#            ^ @w
#                  ^ definition -> @w
  end
end

area(square(2))
# <- definition -> @area-contract @area-fun
# <- references -> @area-contract @area-fun @self
# <- rename newName=size -> @area-contract @area-fun @self
#    ^^^^^^ definition -> @square
circle(1)
# <- references -> @circle @self
is-circle(square(1))
# <- definition -> @circle
# <- references -> @self
# <- rename newName=is-round -> refused
# <- prepareRename -> refused
# <- @is-circle
#  ^ origin -> @is-circle
