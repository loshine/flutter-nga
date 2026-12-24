import 'package:flutter_nga/utils/parser/float_groups.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const left = '<nga_float side="left">L</nga_float>';
  const right = '<nga_float side="right">R</nga_float>';

  test('没有浮动时原样返回', () {
    const html = "a<br/><b>b</b>&amp;<span style='color:red'>c</span>";
    expect(groupNgaFloats(html), same(html));
  });

  test('浮动所在的整行都进入分组，之前的行不受影响', () {
    expect(
      groupNgaFloats('上一行<br>行首$left行尾<br>下一行'),
      '上一行<br><nga_floats>$left<div>行首行尾</div><div>下一行</div></nga_floats>',
    );
  });

  test('空行保留，块元素后紧跟的第一个换行不占行', () {
    expect(
      groupNgaFloats('$left甲<br><br>乙<blockquote>q</blockquote><br><br>丙'),
      '<nga_floats>$left<div>甲</div><div><br></div><div>乙</div>'
      '<blockquote>q</blockquote><div><br></div><div>丙</div></nga_floats>',
    );
  });

  test('分隔线、标题和表格结束环绕', () {
    for (final block in [
      '<hr>',
      '<h3>t</h3>',
      '<table><tbody><tr><td>1</td></tr></tbody></table>',
      '<div style="text-align:center;"><hr></div>',
      // 引用框里有分隔线或表格时，整块排到浮动下方。
      '<blockquote>引用<hr></blockquote>',
      '<blockquote><div><table><tbody><tr><td>1</td></tr></tbody></table>'
          '</div></blockquote>',
    ]) {
      expect(
        groupNgaFloats('$right旁$block后$left'),
        '<nga_floats>$right<div>旁</div></nga_floats>$block'
        '<nga_floats>$left<div>后</div></nga_floats>',
      );
    }
  });

  test('嵌套超过 4 层的浮动按普通内容显示', () {
    var html = '内';
    for (var i = 0; i < 6; i++) {
      html = '$left<div>$html</div>';
    }
    expect('<nga_floats>'.allMatches(groupNgaFloats(html)), hasLength(4));
  });

  test('只影响所在的父元素', () {
    expect(
      groupNgaFloats('外<blockquote>$left内</blockquote>外'),
      '外<blockquote><nga_floats>$left<div>内</div></nga_floats></blockquote>外',
    );
  });
}
