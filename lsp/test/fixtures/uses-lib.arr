import file("lib.arr") as L
include from L: double, data Shape end
#               ^^^^^^ rename newName=twice -> refused
#                            ^^^^^ rename newName=Figure -> refused
double(1)
# <- rename newName=twice -> refused
