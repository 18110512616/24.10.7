/* LuCI 视图：系统 → 备份/升级（内嵌在线升级）
 * 只做包装：直接复用内置 view/system/flash 的实例（LuCI 的 require 返回的是
 * 实例，不是构造函数），在它的渲染结果末尾追加「在线升级」区块。
 * 这样菜单里仍然只有「备份/升级」一项，少一次点击。
 */
'use strict';
'require view';
'require view.system.flash as flashView';
'require fwupgrade-section as section';

return view.extend({
	load: function () {
		return flashView.load();
	},

	render: function (data) {
		return flashView.render(data).then(function (node) {
			node.appendChild(section.render());
			return node;
		});
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
